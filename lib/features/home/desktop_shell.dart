import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../cards/search_screen.dart';
import '../collection/collection_screen.dart';
import '../decks/decks_screen.dart';
import '../life_counter/life_counter_screen.dart';
import '../matches/match_history_screen.dart';
import '../sync/sync_screen.dart';
import '../trades/trade_hub_screen.dart';
import 'profile_screen.dart';
import 'settings_screen.dart';

enum DesktopNavDestination {
  home,
  decks,
  collections,
  trades,
  search,
  history,
  profile,
  sync,
  settings,
}

/// Persistent desktop navigation shell shown on wide web viewports (`>= 960`).
class DesktopWorkspaceShell extends StatefulWidget {
  const DesktopWorkspaceShell({
    super.key,
    required this.store,
    required this.api,
    required this.isWeb,
    this.hasActiveSession = false,
    this.onSyncSessionChanged,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final bool isWeb;
  final bool hasActiveSession;
  final Future<void> Function()? onSyncSessionChanged;

  @override
  State<DesktopWorkspaceShell> createState() => _DesktopWorkspaceShellState();
}

class _DesktopWorkspaceShellState extends State<DesktopWorkspaceShell> {
  DesktopNavDestination _selected = DesktopNavDestination.home;
  bool? _railExtendedOverride;
  int _dashboardEpoch = 0;
  int _tradePendingCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadTradeBadge());
  }

  Future<void> _loadTradeBadge() async {
    try {
      final binder = await TradeClient(store: widget.store).loadLocalBinder();
      if (!mounted) return;
      if (_tradePendingCount != binder.pendingCount) {
        setState(() => _tradePendingCount = binder.pendingCount);
      }
    } catch (_) {}
  }

  void _selectDestination(DesktopNavDestination destination) {
    if (_selected == destination) return;
    setState(() {
      _selected = destination;
      if (destination == DesktopNavDestination.home) {
        _dashboardEpoch++;
      }
    });
    unawaited(_loadTradeBadge());
    if (destination == DesktopNavDestination.home) {
      unawaited(widget.onSyncSessionChanged?.call() ?? Future<void>.value());
    }
  }

  Future<void> _openLifeCounter() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            LifeCounterScreen(store: widget.store, api: widget.api),
      ),
    );
    if (!mounted) return;
    setState(() => _dashboardEpoch++);
    await widget.onSyncSessionChanged?.call();
  }

  Widget _buildActiveView() {
    switch (_selected) {
      case DesktopNavDestination.home:
        return _DesktopDashboard(
          key: ValueKey('desktop-dashboard-$_dashboardEpoch'),
          store: widget.store,
          hasActiveSession: widget.hasActiveSession,
          onSelectDestination: _selectDestination,
          onOpenLifeCounter: _openLifeCounter,
        );
      case DesktopNavDestination.decks:
        return DecksScreen(store: widget.store, api: widget.api);
      case DesktopNavDestination.collections:
        return CollectionScreen(store: widget.store, api: widget.api);
      case DesktopNavDestination.trades:
        return TradeHubScreen(store: widget.store, api: widget.api);
      case DesktopNavDestination.search:
        return SearchScreen(
          store: widget.store,
          api: widget.api,
          onAdded: (_) {
            if (mounted) {
              setState(() => _dashboardEpoch++);
            }
          },
        );
      case DesktopNavDestination.history:
        return MatchHistoryScreen(store: widget.store);
      case DesktopNavDestination.profile:
        return ProfileScreen(store: widget.store, api: widget.api);
      case DesktopNavDestination.sync:
        return SyncScreen(store: widget.store);
      case DesktopNavDestination.settings:
        return SettingsScreen(
          store: widget.store,
          api: widget.api,
          // Forward HomeScreen's web override so web-specific rules stay consistent.
          // ignore: invalid_use_of_visible_for_testing_member
          isWebOverride: widget.isWeb,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final extended =
            _railExtendedOverride ?? (constraints.maxWidth >= 1240);

        return Scaffold(
          body: Row(
            children: [
              NavigationRail(
                backgroundColor: AppTheme.surface,
                extended: extended,
                scrollable: true,
                minWidth: 84,
                minExtendedWidth: 228,
                labelType: extended
                    ? NavigationRailLabelType.none
                    : NavigationRailLabelType.all,
                indicatorColor: AppTheme.accent.withValues(alpha: 0.18),
                selectedIconTheme: const IconThemeData(color: AppTheme.accent),
                unselectedIconTheme: const IconThemeData(color: AppTheme.muted),
                selectedLabelTextStyle: text.labelLarge?.copyWith(
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w700,
                ),
                unselectedLabelTextStyle: text.labelMedium?.copyWith(
                  color: AppTheme.muted,
                ),
                selectedIndex: _selected.index,
                onDestinationSelected: (index) =>
                    _selectDestination(DesktopNavDestination.values[index]),
                leading: _RailHeader(
                  extended: extended,
                  hasActiveSession: widget.hasActiveSession,
                  onToggleExtended: () =>
                      setState(() => _railExtendedOverride = !extended),
                  onOpenLifeCounter: _openLifeCounter,
                ),
                destinations: [
                  const NavigationRailDestination(
                    icon: Icon(Icons.home_outlined),
                    selectedIcon: Icon(Icons.home_rounded),
                    label: Text('Início'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.style_outlined),
                    selectedIcon: Icon(Icons.style_rounded),
                    label: Text('Decks'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.collections_bookmark_outlined),
                    selectedIcon: Icon(Icons.collections_bookmark_rounded),
                    label: Text('Coleções'),
                  ),
                  NavigationRailDestination(
                    icon: Badge(
                      key: const Key('desktop-rail-trade-badge'),
                      isLabelVisible: _tradePendingCount > 0,
                      label: Text('$_tradePendingCount'),
                      child: const Icon(Icons.swap_horiz_outlined),
                    ),
                    selectedIcon: Badge(
                      isLabelVisible: _tradePendingCount > 0,
                      label: Text('$_tradePendingCount'),
                      child: const Icon(Icons.swap_horiz_rounded),
                    ),
                    label: const Text('Trocas'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.search_outlined),
                    selectedIcon: Icon(Icons.search_rounded),
                    label: Text('Buscar'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.emoji_events_outlined),
                    selectedIcon: Icon(Icons.emoji_events_rounded),
                    label: Text('Histórico'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.person_outline_rounded),
                    selectedIcon: Icon(Icons.person_rounded),
                    label: Text('Perfil'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.cloud_outlined),
                    selectedIcon: Icon(Icons.cloud_done_outlined),
                    label: Text('Sincronia'),
                  ),
                  const NavigationRailDestination(
                    icon: Icon(Icons.settings_outlined),
                    selectedIcon: Icon(Icons.settings_rounded),
                    label: Text('Ajustes'),
                  ),
                ],
              ),
              const VerticalDivider(
                width: 1,
                thickness: 1,
                color: Colors.white10,
              ),
              Expanded(
                child: KeyedSubtree(
                  key: ValueKey('desktop-tab-${_selected.name}'),
                  child: _buildActiveView(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _RailHeader extends StatelessWidget {
  const _RailHeader({
    required this.extended,
    required this.hasActiveSession,
    required this.onToggleExtended,
    required this.onOpenLifeCounter,
  });

  final bool extended;
  final bool hasActiveSession;
  final VoidCallback onToggleExtended;
  final VoidCallback onOpenLifeCounter;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (!extended) {
      return SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Expandir menu',
              onPressed: onToggleExtended,
              icon: const Icon(Icons.menu_rounded),
            ),
            const SizedBox(height: 6),
            Image.asset(
              'assets/branding/vault_mark.png',
              width: 28,
              height: 28,
              excludeFromSemantics: true,
            ),
            const SizedBox(height: 12),
            Tooltip(
              message: 'Contador de vida',
              child: IconButton.filled(
                key: const Key('desktop-rail-life-counter'),
                onPressed: onOpenLifeCounter,
                style: IconButton.styleFrom(
                  backgroundColor: AppTheme.accent,
                  foregroundColor: AppTheme.background,
                ),
                icon: const Icon(Icons.favorite_outline_rounded, size: 20),
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: 204,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Image.asset(
                'assets/branding/vault_mark.png',
                width: 28,
                height: 28,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'MTG Vault',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (hasActiveSession)
                Container(
                  key: const Key('desktop-sync-active-dot'),
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.only(right: 4),
                  decoration: const BoxDecoration(
                    color: Color(0xFF4ADE80),
                    shape: BoxShape.circle,
                  ),
                ),
              IconButton(
                tooltip: 'Recolher menu',
                onPressed: onToggleExtended,
                icon: const Icon(Icons.menu_open_rounded, size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('desktop-rail-life-counter'),
            onPressed: onOpenLifeCounter,
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.accent,
              foregroundColor: AppTheme.background,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
            icon: const Icon(Icons.favorite_outline_rounded, size: 18),
            label: const Text(
              'Contador de vida',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopDashboard extends StatefulWidget {
  const _DesktopDashboard({
    super.key,
    required this.store,
    required this.hasActiveSession,
    required this.onSelectDestination,
    required this.onOpenLifeCounter,
  });

  final CollectionStore store;
  final bool hasActiveSession;
  final ValueChanged<DesktopNavDestination> onSelectDestination;
  final VoidCallback onOpenLifeCounter;

  @override
  State<_DesktopDashboard> createState() => _DesktopDashboardState();
}

class _DesktopDashboardState extends State<_DesktopDashboard> {
  bool _loading = true;
  int _totalCards = 0;
  int _folderCount = 0;
  int _deckCount = 0;
  int _matchCount = 0;
  int _winCount = 0;
  SyncSession? _session;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStats());
  }

  Future<void> _loadStats() async {
    try {
      final totalCards = await widget.store.totalQuantity();
      final collections = await widget.store.collections();
      final decks = await widget.store.decks();
      final matches = await widget.store.matches();
      SyncSession? session;
      try {
        session = await SyncClient(store: widget.store).loadSession();
      } catch (_) {}
      if (!mounted) return;
      var wins = 0;
      for (final match in matches) {
        if (match.participants.any((p) => p.isSelf && p.isWinner)) {
          wins += 1;
        }
      }
      setState(() {
        _totalCards = totalCards;
        _folderCount = collections.length;
        _deckCount = decks.length;
        _matchCount = matches.length;
        _winCount = wins;
        _session = session;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hasSession = _session != null || widget.hasActiveSession;
    final winRate = _matchCount > 0
        ? '${((_winCount / _matchCount) * 100).round()}% de aproveitamento'
        : 'nenhuma partida';

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 28),
      child: ResponsivePageBody(
        maxWidth: 1120,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cada carta. A edição certa.',
                        style: text.headlineMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Gerencie sua coleção, decks e partidas no navegador.',
                        style: text.bodyLarge?.copyWith(color: AppTheme.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                ActionChip(
                  avatar: Icon(
                    hasSession
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_outlined,
                    size: 16,
                    color: hasSession
                        ? const Color(0xFF4ADE80)
                        : AppTheme.muted,
                  ),
                  label: Text(
                    _session != null
                        ? 'Sincronizado: ${_session!.username}'
                        : hasSession
                        ? 'Conta conectada'
                        : 'Modo offline',
                  ),
                  onPressed: () =>
                      widget.onSelectDestination(DesktopNavDestination.sync),
                ),
              ],
            ),
            const SizedBox(height: 24),
            LayoutBuilder(
              builder: (context, constraints) {
                final narrow = constraints.maxWidth < 760;
                final cards = [
                  _DashboardHeroCard(
                    key: const Key('desktop-hero-search-card'),
                    title: 'Buscar carta',
                    subtitle: 'Pesquise impressões e adicione à coleção',
                    icon: Icons.search_rounded,
                    primary: true,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.search,
                    ),
                  ),
                  _DashboardHeroCard(
                    key: const Key('desktop-hero-decks-card'),
                    title: 'Abrir Decks',
                    subtitle: 'Monte listas, categorias e curva de mana',
                    icon: Icons.style_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.decks,
                    ),
                  ),
                  _DashboardHeroCard(
                    key: const Key('desktop-hero-life-card'),
                    title: 'Contador de vida',
                    subtitle: 'Mesa completa em tela cheia e Sala Ao Vivo',
                    icon: Icons.favorite_outline_rounded,
                    onTap: widget.onOpenLifeCounter,
                  ),
                ];
                if (narrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < cards.length; i++) ...[
                        cards[i],
                        if (i < cards.length - 1) const SizedBox(height: 12),
                      ],
                    ],
                  );
                }
                return Row(
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      Expanded(child: cards[i]),
                      if (i < cards.length - 1) const SizedBox(width: 14),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: 28),
            Row(
              children: [
                Text(
                  'Resumo local',
                  style: text.titleMedium?.copyWith(color: AppTheme.muted),
                ),
                if (_loading) ...[
                  const SizedBox(width: 12),
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 780 ? 4 : 2;
                final stats = [
                  _DashboardStatCard(
                    label: 'Total de cartas',
                    value: '$_totalCards',
                    detail:
                        '$_folderCount ${_folderCount == 1 ? 'pasta' : 'pastas'}',
                    icon: Icons.collections_bookmark_outlined,
                  ),
                  _DashboardStatCard(
                    label: 'Decks',
                    value: '$_deckCount',
                    detail: _deckCount == 1 ? 'lista ativa' : 'listas ativas',
                    icon: Icons.style_outlined,
                  ),
                  _DashboardStatCard(
                    label: 'Partidas',
                    value: '$_matchCount',
                    detail: _matchCount == 1 ? 'registrada' : 'registradas',
                    icon: Icons.emoji_events_outlined,
                  ),
                  _DashboardStatCard(
                    label: 'Vitórias',
                    value: '$_winCount',
                    detail: winRate,
                    icon: Icons.military_tech_outlined,
                  ),
                ];
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: stats.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: 112,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemBuilder: (_, index) => stats[index],
                );
              },
            ),
            const SizedBox(height: 28),
            Text(
              'Atalhos rápidos',
              style: text.titleMedium?.copyWith(color: AppTheme.muted),
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 920
                    ? 3
                    : constraints.maxWidth >= 580
                    ? 2
                    : 1;
                final tiles = [
                  _QuickJumpTile(
                    title: 'Minhas coleções',
                    subtitle: 'Consulte pastas, filtros e exporte CSV',
                    icon: Icons.collections_bookmark_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.collections,
                    ),
                  ),
                  _QuickJumpTile(
                    title: 'Meus decks',
                    subtitle: 'Edite cartas, categorias e recomendações',
                    icon: Icons.style_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.decks,
                    ),
                  ),
                  _QuickJumpTile(
                    key: const Key('desktop-quick-jump-trades'),
                    title: 'Central de trocas',
                    subtitle: 'Gerencie Have, Want e propostas recebidas',
                    icon: Icons.swap_horiz_rounded,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.trades,
                    ),
                  ),
                  _QuickJumpTile(
                    title: 'Histórico de partidas',
                    subtitle: 'Revise vitórias, revisões de deck e notas',
                    icon: Icons.emoji_events_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.history,
                    ),
                  ),
                  _QuickJumpTile(
                    title: 'Perfil e conquistas',
                    subtitle: 'Veja medalhas desbloqueadas e progresso',
                    icon: Icons.person_outline_rounded,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.profile,
                    ),
                  ),
                  _QuickJumpTile(
                    title: 'Sincronização na nuvem',
                    subtitle: _session != null
                        ? 'Conectado como ${_session!.username}'
                        : 'Entre no servidor para sincronizar dados',
                    icon: Icons.cloud_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.sync,
                    ),
                  ),
                  _QuickJumpTile(
                    title: 'Configurações',
                    subtitle: 'Verifique servidor Sync e catálogo offline',
                    icon: Icons.settings_outlined,
                    onTap: () => widget.onSelectDestination(
                      DesktopNavDestination.settings,
                    ),
                  ),
                ];
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: tiles.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: 94,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemBuilder: (_, index) => tiles[index],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardHeroCard extends StatelessWidget {
  const _DashboardHeroCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.primary = false,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final bg = primary ? AppTheme.accent : AppTheme.surface;
    final fg = primary ? AppTheme.background : AppTheme.foreground;
    final subColor = primary
        ? AppTheme.background.withValues(alpha: 0.85)
        : AppTheme.muted;
    final iconBg = primary
        ? AppTheme.background.withValues(alpha: 0.14)
        : AppTheme.background;
    final iconFg = primary ? AppTheme.background : AppTheme.accent;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 132),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: iconBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: iconFg, size: 24),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: primary ? AppTheme.background : AppTheme.muted,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleLarge?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: subColor),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashboardStatCard extends StatelessWidget {
  const _DashboardStatCard({
    required this.label,
    required this.value,
    required this.detail,
    required this.icon,
  });

  final String label;
  final String value;
  final String detail;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelMedium?.copyWith(color: AppTheme.muted),
                ),
              ),
              Icon(icon, size: 16, color: AppTheme.muted),
            ],
          ),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.headlineSmall?.copyWith(
              color: AppTheme.accent,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall?.copyWith(color: AppTheme.muted),
          ),
        ],
      ),
    );
  }
}

class _QuickJumpTile extends StatelessWidget {
  const _QuickJumpTile({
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
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: AppTheme.accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppTheme.muted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
