import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/api_cache.dart';
import '../../data/catalog_distribution.dart';
import '../../data/collection_store.dart';
import '../../data/edition_library.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../domain/price_service.dart';
import '../../recognition/ocr_language.dart';
import '../../recognition/scan_profile.dart';
import '../scanner/catalog_screen.dart';
import '../scanner/edition_library_screen.dart';
import '../shared/card_widgets.dart';
import '../sync/sync_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.store,
    required this.api,
    this.syncClient,
    this.catalog,
    this.distribution,
    @visibleForTesting this.isWebOverride,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final SyncClient? syncClient;
  final LocalCatalog? catalog;
  final CatalogDistribution? distribution;
  @visibleForTesting
  final bool? isWebOverride;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _defaultServerUrl = 'http://192.168.15.4:8090';

  bool get _isWeb => widget.isWebOverride ?? kIsWeb;

  late final SyncClient _syncClient =
      widget.syncClient ?? SyncClient(store: widget.store);
  late final LocalCatalog _catalog =
      widget.catalog ?? LocalCatalog(widget.store);
  late final CatalogDistribution _distribution =
      widget.distribution ?? CatalogDistribution(_catalog);

  SyncSession? _session;
  ServerHealthStatus? _serverHealth;
  String? _healthError;
  bool _loading = true;
  bool _syncBusy = false;
  bool _healthChecking = false;
  bool _catalogLoading = true;
  Future<void>? _catalogLoadFuture;

  ScanProfile _scanProfile = ScanProfile.balanced;
  OcrLanguage _ocrLanguage = OcrLanguage.automatic;
  DisplayCurrency _currency = DisplayCurrency.usd;
  double _brlMultiplier = 1.0;
  FxRateSnapshot? _fxRate;
  bool _fxRefreshing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _catalogLoadFuture = _loadCatalog();
  }

  Future<void> _load() async {
    try {
      final session = await _syncClient.loadSession();
      final profileEntry = _isWeb
          ? null
          : await widget.store.readCache('mtg-local:scanner:profile');
      final langEntry = _isWeb
          ? null
          : await widget.store.readCache('mtg-local:scanner:ocr-language');
      final currency = await PriceService.loadDisplayCurrency(widget.store);
      final multiplier = await PriceService.loadBrlMultiplier(widget.store);
      if (!mounted) return;
      setState(() {
        _session = session;
        _currency = currency;
        _brlMultiplier = multiplier;
        if (profileEntry != null) {
          _scanProfile = ScanProfile.values.firstWhere(
            (p) => p.name == profileEntry.body,
            orElse: () => ScanProfile.balanced,
          );
        }
        if (langEntry != null) {
          _ocrLanguage = OcrLanguage.values.firstWhere(
            (l) => l.name == langEntry.body,
            orElse: () => OcrLanguage.automatic,
          );
        }
        _loading = false;
      });
      unawaited(_loadFxRate());
      await _checkServerHealth(session?.serverUrl ?? _defaultServerUrl);
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        showError(context, error);
      }
    }
  }

  Future<void> _checkServerHealth(String serverUrl) async {
    final target = serverUrl.trim();
    if (target.isEmpty) return;
    if (mounted) {
      setState(() {
        _healthChecking = true;
        _healthError = null;
      });
    }
    try {
      final health = await _syncClient.checkServerHealth(target);
      if (!mounted) return;
      setState(() {
        _serverHealth = health;
        _healthError = null;
        _healthChecking = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _serverHealth = null;
        _healthError = error.toString();
        _healthChecking = false;
      });
    }
  }

  Future<void> _loadCatalog() async {
    if (widget.catalog != null || _catalog.ready) {
      if (mounted) setState(() => _catalogLoading = false);
      return;
    }
    try {
      await _distribution.load();
    } catch (_) {
      // Catalog screen still remains accessible even if optional assets fail to load.
    } finally {
      if (mounted) setState(() => _catalogLoading = false);
    }
  }

  Future<void> _pushAll() async {
    final session = _session;
    if (session == null || _syncBusy) return;
    setState(() => _syncBusy = true);
    try {
      final summary = await _syncClient.pushAll(session);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Enviado: ${summary.decks} decks, ${summary.cards} cartas (${summary.collections} pastas) e ${summary.matches} partidas.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  Future<void> _pullAll() async {
    final session = _session;
    if (session == null || _syncBusy) return;
    setState(() => _syncBusy = true);
    try {
      final summary = await _syncClient.pullAll(session);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sincronizado: ${summary.decks} decks, ${summary.cards} cartas (${summary.collections} pastas) e ${summary.matches} partidas.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) showError(context, error);
    } finally {
      if (mounted) setState(() => _syncBusy = false);
    }
  }

  Future<void> _openSyncScreen() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SyncScreen(
          store: widget.store,
          syncClient: widget.syncClient,
        ),
      ),
    );
    if (mounted) {
      await _load();
    }
  }

  Future<void> _openCatalogScreen() async {
    if (_catalogLoadFuture != null) {
      await _catalogLoadFuture;
    }
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CatalogScreen(
          catalog: _catalog,
          api: widget.api,
          distribution: _distribution,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openEditionLibrary() async {
    final library = EditionLibrary(widget.store);
    try {
      await library.load();
    } catch (_) {}
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            EditionLibraryScreen(library: library, api: widget.api),
      ),
    );
  }

  Future<void> _setScanProfile(ScanProfile profile) async {
    setState(() => _scanProfile = profile);
    try {
      await widget.store.writeCache(
        'mtg-local:scanner:profile',
        CacheEntry(profile.name, DateTime.utc(2100)),
      );
    } catch (_) {}
  }

  Future<void> _setOcrLanguage(OcrLanguage language) async {
    setState(() => _ocrLanguage = language);
    try {
      await widget.store.writeCache(
        'mtg-local:scanner:ocr-language',
        CacheEntry(language.name, DateTime.utc(2100)),
      );
    } catch (_) {}
  }

  Future<void> _loadFxRate({bool forceRefresh = false}) async {
    if (mounted) setState(() => _fxRefreshing = true);
    try {
      final rate = await PriceService.loadUsdToBrlRate(
        widget.store,
        forceRefresh: forceRefresh,
      );
      if (!mounted) return;
      setState(() {
        _fxRate = rate;
        _fxRefreshing = false;
      });
    } catch (_) {
      if (mounted) setState(() => _fxRefreshing = false);
    }
  }

  Future<void> _setCurrency(DisplayCurrency currency) async {
    setState(() => _currency = currency);
    try {
      await PriceService.saveDisplayCurrency(widget.store, currency);
    } catch (_) {}
  }

  Future<void> _setBrlMultiplier(double value) async {
    final rounded = double.parse(value.toStringAsFixed(2));
    setState(() => _brlMultiplier = rounded);
    try {
      await PriceService.saveBrlMultiplier(widget.store, rounded);
    } catch (_) {}
  }

  String _formatLastSync(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toLocal();
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day/$month/${dt.year} $hour:$minute';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final session = _session;

    return Scaffold(
      appBar: AppBar(title: const Text('Configurações')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ResponsivePageBody(
                  maxWidth: 780,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Conta & Sincronização',
                        style: text.titleMedium?.copyWith(
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: session != null
                                          ? const Color(0xFF4ADE80)
                                          : AppTheme.muted,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      session != null
                                          ? 'Conectado como ${session.username}'
                                          : 'Nenhuma conta conectada',
                                      style: text.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Verificar servidor Sync',
                                    onPressed: _healthChecking
                                        ? null
                                        : () => _checkServerHealth(
                                            session?.serverUrl ??
                                                _defaultServerUrl,
                                          ),
                                    icon: const Icon(Icons.refresh, size: 20),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                session != null
                                    ? session.serverUrl
                                    : 'Faça login para sincronizar Decks, Coleção, Pastas e Histórico.',
                                style: text.bodySmall?.copyWith(
                                  color: AppTheme.muted,
                                ),
                              ),
                              if (session?.lastSyncMs != null) ...[
                                const SizedBox(height: 4),
                                Text(
                                  'Última sincronização: ${_formatLastSync(session!.lastSyncMs!)}',
                                  style: text.bodySmall?.copyWith(
                                    color: AppTheme.muted,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 10),
                              _buildServerHealthBadge(text),
                              const SizedBox(height: 14),
                              if (session != null) ...[
                                Row(
                                  children: [
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: _syncBusy ? null : _pushAll,
                                        icon: const Icon(
                                          Icons.cloud_upload_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Enviar tudo'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: _syncBusy ? null : _pullAll,
                                        icon: const Icon(
                                          Icons.cloud_download_outlined,
                                          size: 18,
                                        ),
                                        label: const Text('Baixar tudo'),
                                      ),
                                    ),
                                  ],
                                ),
                                if (_syncBusy) ...[
                                  const SizedBox(height: 10),
                                  const LinearProgressIndicator(),
                                ],
                                const SizedBox(height: 8),
                                TextButton.icon(
                                  onPressed: _syncBusy ? null : _openSyncScreen,
                                  icon: const Icon(
                                    Icons.manage_accounts_outlined,
                                  ),
                                  label: const Text(
                                    'Gerenciar conta e compartilhar decks',
                                  ),
                                ),
                              ] else ...[
                                FilledButton.icon(
                                  onPressed: _syncBusy ? null : _openSyncScreen,
                                  icon: const Icon(
                                    Icons.login_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Entrar na conta'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 22),
                      Text(
                        'Catálogo offline e atualizações',
                        style: text.titleMedium?.copyWith(
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          onTap: _openCatalogScreen,
                          leading: const Icon(
                            Icons.offline_pin_outlined,
                            color: AppTheme.accent,
                          ),
                          title: const Text('Catálogo offline e referências'),
                          subtitle: Text(
                            _catalogLoading
                                ? 'Carregando base local…'
                                : _catalog.ready
                                ? '${_catalog.identityCount} cartas · ${_catalog.cards.length} impressões · ${_catalog.fresh ? 'base recente' : 'atualização recomendada'}'
                                : 'Verificar pacotes offline no aparelho',
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                        ),
                      ),
                      const SizedBox(height: 22),
                      Text(
                        'Preços e Moeda',
                        style: text.titleMedium?.copyWith(
                          color: AppTheme.accent,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Moeda principal na coleção e trocas',
                                      style: text.titleSmall,
                                    ),
                                  ),
                                  SegmentedButton<DisplayCurrency>(
                                    key: const Key('settings-currency-switch'),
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
                                    onSelectionChanged: (selection) {
                                      if (selection.isNotEmpty) {
                                        unawaited(
                                          _setCurrency(selection.first),
                                        );
                                      }
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Câmbio USD/BRL: R\$ ${(_fxRate?.usdToBrl ?? PriceService.defaultUsdToBrl).toStringAsFixed(2).replaceAll('.', ',')}${_fxRate?.isFallback == true ? ' (fallback offline)' : ''}',
                                      style: text.bodySmall?.copyWith(
                                        color: AppTheme.muted,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Atualizar cotação do dólar',
                                    onPressed: _fxRefreshing
                                        ? null
                                        : () => _loadFxRate(forceRefresh: true),
                                    icon: const Icon(Icons.refresh, size: 18),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Ajuste de mercado BR (${_brlMultiplier.toStringAsFixed(2)}×)',
                                      style: text.bodySmall?.copyWith(
                                        color: AppTheme.muted,
                                      ),
                                    ),
                                  ),
                                  if ((_brlMultiplier - 1.0).abs() > 0.01)
                                    TextButton(
                                      onPressed: () => _setBrlMultiplier(1.0),
                                      child: const Text('Resetar 1.0×'),
                                    ),
                                ],
                              ),
                              Slider(
                                value: _brlMultiplier.clamp(0.5, 2.0),
                                min: 0.5,
                                max: 2.0,
                                divisions: 30,
                                label: '${_brlMultiplier.toStringAsFixed(2)}×',
                                onChanged: (v) =>
                                    unawaited(_setBrlMultiplier(v)),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (!_isWeb) ...[
                        const SizedBox(height: 22),
                        Text(
                          'Preferências do Scanner',
                          style: text.titleMedium?.copyWith(
                            color: AppTheme.accent,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                DropdownButtonFormField<ScanProfile>(
                                  initialValue: _scanProfile,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Perfil de leitura',
                                  ),
                                  items: ScanProfile.values
                                      .map(
                                        (p) => DropdownMenuItem(
                                          value: p,
                                          child: Text(p.label),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (value) {
                                    if (value != null) {
                                      unawaited(_setScanProfile(value));
                                    }
                                  },
                                ),
                                const SizedBox(height: 12),
                                DropdownButtonFormField<OcrLanguage>(
                                  initialValue: _ocrLanguage,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Idioma de OCR',
                                  ),
                                  items: OcrLanguage.values
                                      .map(
                                        (l) => DropdownMenuItem(
                                          value: l,
                                          child: Text(l.label),
                                        ),
                                      )
                                      .toList(),
                                  onChanged: (value) {
                                    if (value != null) {
                                      unawaited(_setOcrLanguage(value));
                                    }
                                  },
                                ),
                                const Divider(height: 24),
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  onTap: _openEditionLibrary,
                                  leading: const Icon(
                                    Icons.library_books_outlined,
                                  ),
                                  title: const Text(
                                    'Biblioteca de edições offline',
                                  ),
                                  subtitle: const Text(
                                    'Baixar listas de coleções específicas para reconhecimento rápido',
                                  ),
                                  trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildServerHealthBadge(TextTheme text) {
    if (_healthChecking) {
      return Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(
            'Verificando compatibilidade do servidor…',
            style: text.bodySmall?.copyWith(color: AppTheme.muted),
          ),
        ],
      );
    }
    final health = _serverHealth;
    if (health != null) {
      final compatible = health.isCompatible;
      final color = compatible ? Colors.greenAccent : Colors.orangeAccent;
      return Row(
        children: [
          Icon(
            compatible
                ? Icons.verified_outlined
                : Icons.warning_amber_rounded,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              compatible
                  ? 'Servidor compatível (protocolo v${health.protocolVersion})'
                  : 'Servidor desatualizado (protocolo v${health.protocolVersion})',
              style: text.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      );
    }
    return Row(
      children: [
        const Icon(Icons.cloud_off_outlined, size: 16, color: AppTheme.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            _healthError == null
                ? 'Status do servidor não verificado'
                : 'Servidor Sync indisponível no momento',
            style: text.bodySmall?.copyWith(color: AppTheme.muted),
          ),
        ),
      ],
    );
  }
}
