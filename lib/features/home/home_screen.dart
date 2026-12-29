import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../recognition/printed_name_index.dart';
import '../cards/search_screen.dart';
import '../collection/collection_screen.dart';
import '../decks/decks_screen.dart';
import '../life_counter/life_counter_screen.dart';
import '../scanner/scanner_screen.dart';
import '../trades/trade_hub_screen.dart';
import 'desktop_shell.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.store,
    required this.api,
    @visibleForTesting this.isWebOverride,
  });

  final CollectionStore store;
  final ScryfallClient api;
  @visibleForTesting
  final bool? isWebOverride;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  SyncSession? _syncSession;
  int _tradePendingCount = 0;

  bool get _isWeb => widget.isWebOverride ?? kIsWeb;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSyncSession());
    if (!_isWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_warmUpPrintedNames());
      });
    }
  }

  Future<void> _warmUpPrintedNames() async {
    try {
      await PrintedNameIndex.load();
    } catch (_) {
      // Scanner loads the index on demand if warm-up is unavailable.
    }
  }

  Future<void> _loadSyncSession() async {
    try {
      final session = await SyncClient(store: widget.store).loadSession();
      final binder = await TradeClient(store: widget.store).loadLocalBinder();
      if (!mounted) return;
      setState(() {
        _syncSession = session;
        _tradePendingCount = binder.pendingCount;
      });
    } catch (_) {
      // Account indicator remains off if cache cannot be read.
    }
  }

  Future<void> _openQuickRoute(Widget page) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => page),
    );
    if (mounted) {
      unawaited(_loadSyncSession());
    }
  }

  Future<void> _openSettings() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SettingsScreen(
          store: widget.store,
          api: widget.api,
          // Forward HomeScreen's test override so navigation tests stay consistent.
          // ignore: invalid_use_of_visible_for_testing_member
          isWebOverride: widget.isWebOverride,
        ),
      ),
    );
    if (mounted) {
      await _loadSyncSession();
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final api = widget.api;
    final isWeb = _isWeb;
    final text = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, rootConstraints) {
        if (isWeb && rootConstraints.maxWidth >= 960) {
          return DesktopWorkspaceShell(
            store: store,
            api: api,
            isWeb: isWeb,
            hasActiveSession: _syncSession != null,
            onSyncSessionChanged: _loadSyncSession,
          );
        }

        return Scaffold(
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: LayoutBuilder(
                  builder: (context, outerConstraints) {
                    final viewportW = outerConstraints.maxWidth;
                    final viewportH = outerConstraints.maxHeight;
                    final tiny = viewportW < 340 || viewportH < 600;
                    final hPad = viewportW < 340 ? 16.0 : 22.0;
                    final vPad = viewportH < 600 ? 12.0 : 20.0;
                    final showSubtitle = viewportH >= 660;
                    final showFooter = viewportH >= 580;

                    return Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: hPad,
                        vertical: vPad,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _HomeTopHeader(
                            hasActiveSession: _syncSession != null,
                            compact: viewportW < 350,
                            onOpenSettings: _openSettings,
                          ),
                          SizedBox(height: tiny ? 12 : 22),
                          if (viewportH >= 480) ...[
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                tiny
                                    ? 'Cada carta. A edição certa.'
                                    : 'Cada carta.\nA edição certa.',
                                style:
                                    (tiny
                                            ? text.headlineSmall
                                            : text.headlineLarge)
                                        ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                          height: 1.12,
                                        ),
                              ),
                            ),
                            if (showSubtitle) ...[
                              const SizedBox(height: 8),
                              Text(
                                isWeb
                                    ? 'Busque, confira e organize sua coleção de Magic.'
                                    : 'Reconheça, confira e organize sua coleção de Magic.',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyMedium?.copyWith(
                                  color: AppTheme.muted,
                                ),
                              ),
                            ],
                            SizedBox(height: tiny ? 12 : 22),
                          ],
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, area) {
                                final gap = tiny ? 10.0 : 14.0;
                                final showQuickBar = area.maxHeight >= 230;
                                final quickBarHeight = tiny ? 34.0 : 38.0;
                                final quickBarGap = tiny ? 8.0 : 12.0;
                                final reservedQuick = showQuickBar
                                    ? (quickBarHeight + quickBarGap)
                                    : 0.0;
                                final colWidth = math.max(
                                  100.0,
                                  (area.maxWidth - gap) / 2,
                                );
                                final maxCardsHeight =
                                    area.maxHeight - reservedQuick;
                                final squareHeight = math.min(
                                  colWidth,
                                  math.max(90.0, (maxCardsHeight - gap) * 0.56),
                                );
                                final remainingAfterSquare = math.max(
                                  72.0,
                                  maxCardsHeight - squareHeight - gap,
                                );
                                final heroHeight = math.min(
                                  178.0,
                                  remainingAfterSquare,
                                );

                                return Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(
                                      height: heroHeight,
                                      child: isWeb
                                          ? _HomeHeroCard(
                                              key: const Key(
                                                'home-hero-search-card',
                                              ),
                                              title: 'Buscar carta',
                                              subtitle:
                                                  'Pesquise cartas, edições e adicione à coleção',
                                              icon: Icons.search_rounded,
                                              onTap: () => _openQuickRoute(
                                                SearchScreen(
                                                  store: store,
                                                  api: api,
                                                ),
                                              ),
                                            )
                                          : _HomeHeroCard(
                                              key: const Key(
                                                'home-hero-scanner-card',
                                              ),
                                              title: 'Scanner rápido',
                                              subtitle:
                                                  'Catalogue várias cartas em sequência',
                                              icon: Icons.bolt_rounded,
                                              onTap: () => _openQuickRoute(
                                                ScannerScreen(
                                                  store: store,
                                                  api: api,
                                                  quick: true,
                                                ),
                                              ),
                                            ),
                                    ),
                                    SizedBox(height: gap),
                                    SizedBox(
                                      height: squareHeight,
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: _HomeSquareCard(
                                              title: 'Perfil',
                                              subtitle:
                                                  'Coleções, Decks e Histórico',
                                              icon:
                                                  Icons.person_outline_rounded,
                                              badgeCount: _tradePendingCount,
                                              onTap: () => _openQuickRoute(
                                                ProfileScreen(
                                                  store: store,
                                                  api: api,
                                                ),
                                              ),
                                            ),
                                          ),
                                          SizedBox(width: gap),
                                          Expanded(
                                            child: _HomeSquareCard(
                                              title: 'Contador de vida',
                                              subtitle: 'Mesa & Sala Ao Vivo',
                                              icon: Icons
                                                  .favorite_outline_rounded,
                                              onTap: () => _openQuickRoute(
                                                LifeCounterScreen(
                                                  store: store,
                                                  api: api,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (showQuickBar) ...[
                                      SizedBox(height: quickBarGap),
                                      SizedBox(
                                        height: quickBarHeight,
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: _HomeQuickPill(
                                                key: const Key(
                                                  'home-quick-collections',
                                                ),
                                                icon: Icons
                                                    .collections_bookmark_outlined,
                                                label: 'Coleções',
                                                compact: tiny,
                                                onTap: () => _openQuickRoute(
                                                  CollectionScreen(
                                                    store: store,
                                                    api: api,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            SizedBox(width: tiny ? 6.0 : 8.0),
                                            Expanded(
                                              child: _HomeQuickPill(
                                                key: const Key(
                                                  'home-quick-decks',
                                                ),
                                                icon: Icons.style_outlined,
                                                label: 'Decks',
                                                compact: tiny,
                                                onTap: () => _openQuickRoute(
                                                  DecksScreen(
                                                    store: store,
                                                    api: api,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            SizedBox(width: tiny ? 6.0 : 8.0),
                                            Expanded(
                                              child: _HomeQuickPill(
                                                key: const Key(
                                                  'home-quick-trades',
                                                ),
                                                icon: Icons.swap_horiz_rounded,
                                                label: 'Trocas',
                                                compact: tiny,
                                                showBadge:
                                                    _tradePendingCount > 0,
                                                onTap: () => _openQuickRoute(
                                                  TradeHubScreen(
                                                    store: store,
                                                    api: api,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (!isWeb) ...[
                                              SizedBox(
                                                width: tiny ? 6.0 : 8.0,
                                              ),
                                              Expanded(
                                                child: _HomeQuickPill(
                                                  key: const Key(
                                                    'home-quick-search',
                                                  ),
                                                  icon: Icons.search_rounded,
                                                  label: 'Buscar',
                                                  compact: tiny,
                                                  onTap: () => _openQuickRoute(
                                                    SearchScreen(
                                                      store: store,
                                                      api: api,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ),
                          if (showFooter) ...[
                            const SizedBox(height: 12),
                            Text(
                              'Sua coleção começa com a impressão correta.',
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HomeTopHeader extends StatelessWidget {
  const _HomeTopHeader({
    required this.hasActiveSession,
    required this.compact,
    required this.onOpenSettings,
  });

  final bool hasActiveSession;
  final bool compact;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Image.asset(
          'assets/branding/vault_mark.png',
          width: compact ? 32 : 38,
          height: compact ? 32 : 38,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'MTG Vault',
              style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _HeaderChipButton(
          key: const Key('home-settings-button'),
          tooltip: 'Conta e Configurações',
          icon: Icons.settings_outlined,
          label: 'Ajustes',
          compact: compact,
          showGreenDot: hasActiveSession,
          onTap: onOpenSettings,
        ),
      ],
    );
  }
}

class _HeaderChipButton extends StatelessWidget {
  const _HeaderChipButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.label,
    required this.compact,
    required this.onTap,
    this.showGreenDot = false,
  });

  final String tooltip;
  final IconData icon;
  final String label;
  final bool compact;
  final bool showGreenDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: 8,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showGreenDot) ...[
                  Container(
                    key: const Key('home-sync-active-dot'),
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: Color(0xFF4ADE80),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                ],
                Icon(icon, size: 18, color: AppTheme.foreground),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: AppTheme.foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeHeroCard extends StatelessWidget {
  const _HomeHeroCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.accent,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxHeight < 108;
            final iconBox = compact ? 40.0 : 52.0;
            return Padding(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 16 : 20,
                vertical: compact ? 10 : 16,
              ),
              child: Row(
                children: [
                  Container(
                    width: iconBox,
                    height: iconBox,
                    decoration: BoxDecoration(
                      color: AppTheme.background.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(compact ? 12 : 16),
                    ),
                    child: Icon(
                      icon,
                      color: AppTheme.background,
                      size: compact ? 24 : 32,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              title,
                              style: text.headlineSmall?.copyWith(
                                color: AppTheme.background,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Flexible(
                          child: Text(
                            subtitle,
                            maxLines: compact ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              color: AppTheme.background.withValues(
                                alpha: 0.85,
                              ),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: AppTheme.background,
                    size: compact ? 22 : 28,
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HomeSquareCard extends StatelessWidget {
  const _HomeSquareCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.badgeCount = 0,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxHeight < 130 || constraints.maxWidth < 140;
            final iconBox = compact ? 34.0 : 42.0;
            return Padding(
              padding: EdgeInsets.all(compact ? 12 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        width: iconBox,
                        height: iconBox,
                        decoration: BoxDecoration(
                          color: AppTheme.background,
                          borderRadius: BorderRadius.circular(compact ? 10 : 13),
                        ),
                        child: Icon(
                          icon,
                          color: AppTheme.accent,
                          size: compact ? 20 : 24,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (badgeCount > 0) ...[
                            Container(
                              key: const Key('home-profile-trade-badge'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.redAccent,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$badgeCount',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Icon(
                            Icons.chevron_right_rounded,
                            color: AppTheme.muted,
                            size: compact ? 18 : 20,
                          ),
                        ],
                      ),
                    ],
                  ),
                  SizedBox(height: compact ? 4 : 8),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.bottomLeft,
                      child: SizedBox(
                        width: math.max(
                          40.0,
                          constraints.maxWidth - (compact ? 24 : 32),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleMedium?.copyWith(
                                color: AppTheme.foreground,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              subtitle,
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.bodySmall?.copyWith(
                                color: AppTheme.muted,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _HomeQuickPill extends StatelessWidget {
  const _HomeQuickPill({
    super.key,
    required this.icon,
    required this.label,
    required this.compact,
    required this.onTap,
    this.showBadge = false,
  });

  final IconData icon;
  final String label;
  final bool compact;
  final VoidCallback onTap;
  final bool showBadge;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: compact ? 15 : 17,
                color: AppTheme.accent,
              ),
              SizedBox(width: compact ? 3 : 5),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: text.labelMedium?.copyWith(
                      color: AppTheme.foreground,
                      fontWeight: FontWeight.w600,
                      fontSize: compact ? 11.5 : 12.5,
                    ),
                  ),
                ),
              ),
              if (showBadge) ...[
                const SizedBox(width: 4),
                Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
