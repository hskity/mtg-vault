import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/achievement_audio.dart';
import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../data/trade_client.dart';
import '../../domain/achievements.dart';
import '../collection/collection_screen.dart';
import '../decks/decks_screen.dart';
import '../matches/match_history_screen.dart';
import '../sync/sync_screen.dart';
import '../trades/trade_hub_screen.dart';
import 'settings_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.store,
    required this.api,
    this.syncClient,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final SyncClient? syncClient;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final SyncClient _syncClient =
      widget.syncClient ?? SyncClient(store: widget.store);
  late final TradeClient _tradeClient = TradeClient(store: widget.store);
  bool _loading = true;
  bool _autoSynced = false;
  String? _error;
  int _totalCards = 0;
  int _folderCount = 0;
  int _deckCount = 0;
  int _matchCount = 0;
  int _winCount = 0;
  int _tradeHaveCount = 0;
  int _tradeWantCount = 0;
  int _tradePendingCount = 0;
  Map<String, DateTime> _unlockedAchievements = const {};

  @override
  void initState() {
    super.initState();
    _loadStats();
    unawaited(_syncInBackground());
  }

  Future<void> _syncInBackground({bool force = false}) async {
    final summary = await _syncClient.tryAutoSync(force: force);
    if (summary == null || !mounted) return;
    await _loadStats(showLoading: false);
    if (!mounted) return;
    setState(() => _autoSynced = true);
  }

  Future<void> _loadStats({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final totalCards = await widget.store.totalQuantity();
      final collections = await widget.store.collections();
      final decks = await widget.store.decks();
      final matches = await widget.store.matches();
      await syncProgressAchievements(widget.store);
      final unlockedAchievements = await widget.store
          .loadUnlockedAchievements();
      final localBinder = await _tradeClient.loadLocalBinder();
      var tradeHaveCount = localBinder.have.length;
      var tradeWantCount = localBinder.want.length;
      var tradePendingCount = localBinder.pendingCount;
      final session = await _syncClient.loadSession();
      if (session != null) {
        try {
          final remoteBinder = await _tradeClient.syncOrFetchMyBinder(session);
          tradeHaveCount = remoteBinder.have.length;
          tradeWantCount = remoteBinder.want.length;
          tradePendingCount = remoteBinder.pendingCount;
        } catch (_) {}
      }
      if (!mounted) return;
      var wins = 0;
      for (final m in matches) {
        if (m.participants.any((p) => p.isSelf && p.isWinner)) {
          wins += 1;
        }
      }
      setState(() {
        _totalCards = totalCards;
        _folderCount = collections.length;
        _deckCount = decks.length;
        _matchCount = matches.length;
        _winCount = wins;
        _tradeHaveCount = tradeHaveCount;
        _tradeWantCount = tradeWantCount;
        _tradePendingCount = tradePendingCount;
        _unlockedAchievements = unlockedAchievements;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (showLoading && mounted) {
        setState(() {
          _error = error.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _openAndRefresh(Widget screen) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => screen),
    );
    if (mounted) {
      await _loadStats();
    }
  }

  void _onTapAchievement(
    AchievementDefinition achievement,
    DateTime? unlockedAt,
  ) {
    if (unlockedAt == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Conquista bloqueada: ${achievement.description}'),
          ),
        );
      return;
    }
    unawaited(AchievementAudio.playAsset(achievement.soundAsset));
    final local = unlockedAt.toLocal();
    final dateLabel =
        '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: AppTheme.accent.withValues(alpha: 0.65),
            width: 1.5,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (achievement.iconCodePoint == null)
              Image.asset(achievement.medalAsset, width: 120, height: 120)
            else
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.55),
                    width: 2,
                  ),
                ),
                child: Icon(
                  _achievementIconData(achievement),
                  size: 48,
                  color: AppTheme.accent,
                ),
              ),
            const SizedBox(height: 12),
            Text(
              achievement.title,
              textAlign: TextAlign.center,
              style: Theme.of(ctx).textTheme.headlineSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              achievement.description,
              textAlign: TextAlign.center,
              style: Theme.of(
                ctx,
              ).textTheme.bodyMedium?.copyWith(color: AppTheme.foreground),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                'Desbloqueada em $dateLabel',
                style: Theme.of(ctx).textTheme.labelSmall?.copyWith(
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () =>
                unawaited(AchievementAudio.playAsset(achievement.soundAsset)),
            icon: const Icon(Icons.volume_up_rounded, size: 18),
            label: const Text('Tocar som'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final store = widget.store;
    final api = widget.api;
    final navCards = [
      _ProfileNavData(
        title: 'Minhas coleções',
        subtitle: 'Consulte suas cartas, pastas e quantidades.',
        badge:
            '$_totalCards ${_totalCards == 1 ? 'carta' : 'cartas'} · $_folderCount ${_folderCount == 1 ? 'pasta' : 'pastas'}',
        icon: Icons.collections_bookmark_outlined,
        onTap: () => _openAndRefresh(CollectionScreen(store: store, api: api)),
      ),
      _ProfileNavData(
        title: 'Trocas (Have / Want)',
        subtitle:
            'Compartilhe suas cartas para troca e gerencie interesses recebidos.',
        badge: _tradePendingCount > 0
            ? '$_tradePendingCount ${_tradePendingCount == 1 ? 'interesse pendente' : 'interesses pendentes'}'
            : '$_tradeHaveCount Have · $_tradeWantCount Want',
        icon: Icons.swap_horiz_rounded,
        onTap: () => _openAndRefresh(
          TradeHubScreen(
            store: store,
            api: api,
            syncClient: widget.syncClient,
            initialTab: _tradePendingCount > 0 ? 2 : 0,
          ),
        ),
      ),
      _ProfileNavData(
        title: 'Meus decks',
        subtitle: 'Monte listas, categorias e curva de mana.',
        badge: '$_deckCount ${_deckCount == 1 ? 'deck' : 'decks'}',
        icon: Icons.style_outlined,
        onTap: () => _openAndRefresh(
          DecksScreen(store: store, api: api, syncClient: widget.syncClient),
        ),
      ),
      _ProfileNavData(
        title: 'Histórico de partidas',
        subtitle: 'Vitórias, edições dos decks e comparações.',
        badge: '$_matchCount ${_matchCount == 1 ? 'partida' : 'partidas'}',
        icon: Icons.emoji_events_outlined,
        onTap: () => _openAndRefresh(
          MatchHistoryScreen(store: store, syncClient: widget.syncClient),
        ),
      ),
      _ProfileNavData(
        title: 'Sincronização',
        subtitle: 'Gerencie sua conta na nuvem e compartilhe decks.',
        badge: 'Nuvem e códigos',
        icon: Icons.cloud_outlined,
        onTap: () => _openAndRefresh(
          SyncScreen(store: store, syncClient: widget.syncClient),
        ),
      ),
      _ProfileNavData(
        title: 'Configurações',
        subtitle: 'Status do servidor, catálogo offline e preferências.',
        badge: 'Ajustes do app',
        icon: Icons.settings_outlined,
        onTap: () => _openAndRefresh(
          SettingsScreen(
            store: store,
            api: api,
            syncClient: widget.syncClient,
          ),
        ),
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Perfil'),
        actions: [
          if (_autoSynced)
            const Padding(
              padding: EdgeInsets.only(right: 12),
              child: Tooltip(
                message: 'Sincronizado',
                child: Icon(
                  Icons.cloud_done_outlined,
                  size: 18,
                  color: Color(0xFF4ADE80),
                ),
              ),
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 780;
          return RefreshIndicator(
            onRefresh: () async {
              await _syncInBackground(force: true);
              await _loadStats(showLoading: false);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                DesktopConstrainedSliver(
                  maxWidth: 1080,
                  minHorizontalPadding: 20,
                  top: 20,
                  bottom: 12,
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_loading) ...[
                          const LinearProgressIndicator(),
                          const SizedBox(height: 14),
                        ],
                        if (_error != null) ...[
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Erro ao carregar resumo: $_error'),
                                  TextButton(
                                    onPressed: _loadStats,
                                    child: const Text('Tentar novamente'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: _ProfileStatTile(
                                label: 'Cartas',
                                value: '$_totalCards',
                                detail:
                                    '$_folderCount ${_folderCount == 1 ? 'pasta' : 'pastas'}',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ProfileStatTile(
                                label: 'Decks',
                                value: '$_deckCount',
                                detail: _deckCount == 1 ? 'lista' : 'listas',
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ProfileStatTile(
                                label: 'Partidas',
                                value: '$_matchCount',
                                detail: _winCount > 0
                                    ? '$_winCount ${_winCount == 1 ? 'vitória' : 'vitórias'}'
                                    : 'salvas',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Seu espaço',
                          style: text.titleMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isDesktop)
                  DesktopConstrainedSliver(
                    maxWidth: 1080,
                    minHorizontalPadding: 20,
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 360,
                            mainAxisExtent: 170,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final item = navCards[index];
                        return _ProfileNavCard(
                          title: item.title,
                          subtitle: item.subtitle,
                          badge: item.badge,
                          icon: item.icon,
                          onTap: item.onTap,
                          compact: true,
                        );
                      }, childCount: navCards.length),
                    ),
                  )
                else
                  DesktopConstrainedSliver(
                    maxWidth: 1080,
                    minHorizontalPadding: 20,
                    sliver: SliverList.separated(
                      itemCount: navCards.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final item = navCards[index];
                        return _ProfileNavCard(
                          title: item.title,
                          subtitle: item.subtitle,
                          badge: item.badge,
                          icon: item.icon,
                          onTap: item.onTap,
                        );
                      },
                    ),
                  ),
                DesktopConstrainedSliver(
                  maxWidth: 1080,
                  minHorizontalPadding: 20,
                  top: 24,
                  bottom: 12,
                  sliver: SliverToBoxAdapter(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Conquistas',
                          style: text.titleMedium?.copyWith(
                            color: AppTheme.muted,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.surface,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${_unlockedAchievements.length}/${AchievementCatalog.all.length}',
                            style: text.labelSmall?.copyWith(
                              color: _unlockedAchievements.isNotEmpty
                                  ? AppTheme.accent
                                  : AppTheme.muted,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isDesktop)
                  DesktopConstrainedSliver(
                    maxWidth: 1080,
                    minHorizontalPadding: 20,
                    bottom: 24,
                    sliver: SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisExtent: 146,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final achievement = AchievementCatalog.all[index];
                        return _AchievementCard(
                          achievement: achievement,
                          unlockedAt: _unlockedAchievements[achievement.id],
                          onTap: () => _onTapAchievement(
                            achievement,
                            _unlockedAchievements[achievement.id],
                          ),
                        );
                      }, childCount: AchievementCatalog.all.length),
                    ),
                  )
                else
                  DesktopConstrainedSliver(
                    maxWidth: 1080,
                    minHorizontalPadding: 20,
                    bottom: 24,
                    sliver: SliverList.separated(
                      itemCount: AchievementCatalog.all.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final achievement = AchievementCatalog.all[index];
                        return _AchievementCard(
                          achievement: achievement,
                          unlockedAt: _unlockedAchievements[achievement.id],
                          onTap: () => _onTapAchievement(
                            achievement,
                            _unlockedAchievements[achievement.id],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ProfileNavData {
  const _ProfileNavData({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.icon,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String badge;
  final IconData icon;
  final VoidCallback onTap;
}

class _ProfileStatTile extends StatelessWidget {
  const _ProfileStatTile({
    required this.label,
    required this.value,
    required this.detail,
  });

  final String label;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium?.copyWith(color: AppTheme.muted)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: text.headlineSmall?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 2),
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

class _ProfileNavCard extends StatelessWidget {
  const _ProfileNavCard({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.icon,
    required this.onTap,
    this.compact = false,
  });

  final String title;
  final String subtitle;
  final String badge;
  final IconData icon;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: AppTheme.accent, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: compact
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      maxLines: compact ? 2 : 3,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.background,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        badge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.chevron_right_rounded, color: AppTheme.muted),
            ],
          ),
        ),
      ),
    );
  }
}

IconData _achievementIconData(AchievementDefinition achievement) =>
    switch (achievement.id) {
      'commander_lethal' => Icons.shield_rounded,
      'combo_architect' => Icons.bolt_rounded,
      'alternate_reality' => Icons.auto_awesome_rounded,
      'blitz_win' => Icons.timer_rounded,
      'marathon_pod' => Icons.hourglass_bottom_rounded,
      'veteran_10_matches' => Icons.military_tech_rounded,
      'win_streak_3' => Icons.local_fire_department_rounded,
      'collector_100' => Icons.collections_bookmark_rounded,
      'collector_1000' => Icons.diamond_rounded,
      'foil_hunter' => Icons.auto_fix_high_rounded,
      'multiverse_folders' => Icons.folder_special_rounded,
      'first_commander_deck' => Icons.style_rounded,
      'complete_deck_owned' => Icons.verified_rounded,
      'binder_published' => Icons.storefront_rounded,
      'high_roller_binder' => Icons.workspace_premium_rounded,
      _ => Icons.emoji_events_rounded,
    };

class _AchievementCard extends StatelessWidget {
  const _AchievementCard({
    required this.achievement,
    required this.unlockedAt,
    required this.onTap,
  });

  static const ColorFilter _greyscaleFilter = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ]);

  final AchievementDefinition achievement;
  final DateTime? unlockedAt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final unlocked = unlockedAt != null;
    final hiddenSecret = !unlocked && achievement.secret;
    final useMedalImage = achievement.iconCodePoint == null;
    final medal = useMedalImage
        ? Image.asset(
            achievement.medalAsset,
            width: 56,
            height: 56,
            filterQuality: FilterQuality.medium,
          )
        : Icon(
            _achievementIconData(achievement),
            size: 30,
            color: unlocked ? AppTheme.accent : AppTheme.muted,
          );

    return Material(
      color: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: unlocked
              ? AppTheme.accent.withValues(alpha: 0.65)
              : Colors.white12,
          width: unlocked ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppTheme.background,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: unlocked
                        ? AppTheme.accent.withValues(alpha: 0.45)
                        : Colors.white10,
                  ),
                ),
                child: Center(
                  child: unlocked
                      ? medal
                      : hiddenSecret
                      ? const Icon(
                          Icons.help_outline,
                          size: 28,
                          color: AppTheme.muted,
                        )
                      : Stack(
                          alignment: Alignment.center,
                          children: [
                            Opacity(
                              opacity: useMedalImage ? 0.32 : 0.4,
                              child: useMedalImage
                                  ? ColorFiltered(
                                      colorFilter: _greyscaleFilter,
                                      child: medal,
                                    )
                                  : medal,
                            ),
                            if (useMedalImage)
                              const Icon(
                                Icons.lock_outline,
                                size: 22,
                                color: AppTheme.muted,
                              ),
                          ],
                        ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            hiddenSecret
                                ? 'Conquista Secreta'
                                : achievement.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: unlocked
                                  ? AppTheme.accent
                                  : AppTheme.muted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.background,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            achievement.category,
                            style: text.labelSmall?.copyWith(
                              color: AppTheme.muted,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      hiddenSecret
                          ? 'Continue jogando para descobrir esta conquista.'
                          : achievement.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: unlocked
                            ? AppTheme.foreground
                            : AppTheme.muted.withValues(alpha: 0.8),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.background,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            unlocked
                                ? Icons.volume_up_rounded
                                : Icons.lock_outline,
                            size: 13,
                            color: unlocked ? AppTheme.accent : AppTheme.muted,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              unlocked
                                  ? 'Desbloqueada · Toque para ouvir'
                                  : 'Bloqueada',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                color:
                                    unlocked ? AppTheme.accent : AppTheme.muted,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                unlocked
                    ? Icons.play_circle_outline_rounded
                    : Icons.chevron_right_rounded,
                color: unlocked ? AppTheme.accent : AppTheme.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
