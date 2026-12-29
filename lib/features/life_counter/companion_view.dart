import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'companion_models.dart';

/// Tactical Companion View ("Meu Celular na Mesa") for live multiplayer matches.
class CompanionView extends StatelessWidget {
  const CompanionView({
    super.key,
    required this.players,
    required this.mySeatIndex,
    required this.focusedPlayerIndex,
    required this.hotkeys,
    required this.triggerFlags,
    required this.spotlightChild,
    required this.onFocusPlayer,
    required this.onResetFocusToSelf,
    required this.onPeekCommanderStart,
    required this.onPeekCommanderEnd,
    required this.onClaimMonarch,
    required this.onToggleTriggerFlag,
    required this.onAddTriggerFlag,
    required this.onRemoveTriggerFlag,
    required this.onTriggerHotkey,
    required this.onEditHotkey,
    this.onOpenCommanderDamage,
  });

  final List<CompanionPlayerViewData> players;
  final int mySeatIndex;
  final int focusedPlayerIndex;
  final List<CompanionHotkey> hotkeys;
  final List<TriggerFlag> triggerFlags;
  final Widget spotlightChild;
  final ValueChanged<int> onFocusPlayer;
  final VoidCallback onResetFocusToSelf;
  final ValueChanged<int> onPeekCommanderStart;
  final VoidCallback onPeekCommanderEnd;
  final ValueChanged<int> onClaimMonarch;
  final ValueChanged<String> onToggleTriggerFlag;
  final VoidCallback onAddTriggerFlag;
  final ValueChanged<String> onRemoveTriggerFlag;
  final ValueChanged<int> onTriggerHotkey;
  final ValueChanged<int> onEditHotkey;
  final ValueChanged<int?>? onOpenCommanderDamage;

  @override
  Widget build(BuildContext context) {
    final opponents = [
      for (final p in players)
        if (p.index != mySeatIndex) p,
    ];
    final focused = players[focusedPlayerIndex.clamp(0, players.length - 1)];
    final isEditingOpponent = focusedPlayerIndex != mySeatIndex;
    final hasReceivedCmdrDamage = opponents.any((p) => p.damageDealtToSelf > 0);
    final opponentStripHeight = hasReceivedCmdrDamage ? 136.0 : 114.0;

    Widget buildOpponentCard(CompanionPlayerViewData opponent) =>
        RepaintBoundary(
          child: _CompanionOpponentCard(
            player: opponent,
            isFocused: focusedPlayerIndex == opponent.index,
            onTap: () => onFocusPlayer(opponent.index),
            onLongPressStart: () => onPeekCommanderStart(opponent.index),
            onLongPressEnd: onPeekCommanderEnd,
            onClaimMonarch: () => onClaimMonarch(opponent.index),
            onOpenCommanderDamage: onOpenCommanderDamage == null
                ? null
                : () => onOpenCommanderDamage!(opponent.index),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (opponents.isNotEmpty)
          SizedBox(
            height: opponentStripHeight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (opponents.length <= 3) {
                    return Row(
                      children: [
                        for (var i = 0; i < opponents.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          Expanded(child: buildOpponentCard(opponents[i])),
                        ],
                      ],
                    );
                  }
                  final cardWidth = ((constraints.maxWidth - 18) / 3.2).clamp(
                    104.0,
                    160.0,
                  );
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: opponents.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (context, idx) => SizedBox(
                      width: cardWidth,
                      child: buildOpponentCard(opponents[idx]),
                    ),
                  );
                },
              ),
            ),
          ),
        _TriggerFlagsBar(
          flags: triggerFlags,
          onToggle: onToggleTriggerFlag,
          onAdd: onAddTriggerFlag,
          onRemove: onRemoveTriggerFlag,
        ),
        if (isEditingOpponent)
          Container(
            margin: const EdgeInsets.fromLTRB(8, 4, 8, 2),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.accent.withValues(alpha: 0.65),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.edit_note,
                  size: 18,
                  color: AppTheme.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Editando: ${focused.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: AppTheme.accent,
                  side: BorderSide.none,
                  labelStyle: const TextStyle(
                    color: AppTheme.background,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                  avatar: const Icon(
                    Icons.person,
                    size: 15,
                    color: AppTheme.background,
                  ),
                  label: const Text('Voltar para mim'),
                  onPressed: onResetFocusToSelf,
                ),
              ],
            ),
          ),
        Expanded(child: RepaintBoundary(child: spotlightChild)),
        RepaintBoundary(
          child: _HotkeysBar(
            hotkeys: hotkeys,
            onTrigger: onTriggerHotkey,
            onEdit: onEditHotkey,
          ),
        ),
      ],
    );
  }
}

/// Shared drag feedback badge when dragging the Monarch crown.
class MonarchDragFeedback extends StatelessWidget {
  const MonarchDragFeedback({super.key});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.accent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.workspace_premium,
              color: AppTheme.background,
              size: 20,
            ),
            SizedBox(width: 4),
            Text(
              'MONARCA',
              style: TextStyle(
                color: AppTheme.background,
                fontWeight: FontWeight.w900,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Icon corresponding to a trigger reminder flag ID.
IconData triggerFlagIcon(String id) => switch (id) {
  'upkeep' => Icons.bolt,
  'draw' => Icons.style_outlined,
  'combat' => Icons.shield_outlined,
  'end' => Icons.nightlight_round,
  _ => Icons.notifications_active_outlined,
};

/// Compact glowing pills displayed inside the life area for active triggers.
class ActiveTriggerFlagsWrap extends StatelessWidget {
  const ActiveTriggerFlagsWrap({
    super.key,
    required this.flags,
  });

  final List<TriggerFlag> flags;

  @override
  Widget build(BuildContext context) {
    if (flags.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final flag in flags)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.background.withValues(alpha: 0.78),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.accent,
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppTheme.accent.withValues(alpha: 0.42),
                  blurRadius: 8,
                  spreadRadius: 0.5,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  triggerFlagIcon(flag.id),
                  size: 12,
                  color: AppTheme.accent,
                ),
                const SizedBox(width: 4),
                Text(
                  flag.label,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.accent,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _OpponentMonarchBadge extends StatelessWidget {
  const _OpponentMonarchBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(left: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.accent,
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(
        Icons.workspace_premium,
        size: 13,
        color: AppTheme.background,
      ),
    );
  }
}

class _CompanionOpponentCard extends StatelessWidget {
  const _CompanionOpponentCard({
    required this.player,
    required this.isFocused,
    required this.onTap,
    required this.onLongPressStart,
    required this.onLongPressEnd,
    required this.onClaimMonarch,
    this.onOpenCommanderDamage,
  });

  final CompanionPlayerViewData player;
  final bool isFocused;
  final VoidCallback onTap;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;
  final VoidCallback onClaimMonarch;
  final VoidCallback? onOpenCommanderDamage;

  @override
  Widget build(BuildContext context) {
    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != player.index,
      onAcceptWithDetails: (_) => onClaimMonarch(),
      builder: (context, candidateData, rejectedData) {
        final crownHover = candidateData.isNotEmpty;
        final borderColor = (isFocused || crownHover)
            ? AppTheme.accent
            : player.isMonarch
            ? AppTheme.accent.withValues(alpha: 0.7)
            : Colors.white24;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPressStart: (_) => onLongPressStart(),
          onLongPressEnd: (_) => onLongPressEnd(),
          onLongPressCancel: onLongPressEnd,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            decoration: BoxDecoration(
              color: crownHover
                  ? Color.alphaBlend(
                      AppTheme.accent.withValues(alpha: 0.25),
                      player.color,
                    )
                  : player.color,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: borderColor,
                width: (isFocused || crownHover)
                    ? 2.5
                    : (player.isMonarch ? 2 : 1),
              ),
              boxShadow: (isFocused || crownHover)
                  ? [
                      BoxShadow(
                        color: AppTheme.accent.withValues(alpha: 0.28),
                        blurRadius: 10,
                      ),
                    ]
                  : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    if (player.isClaimed)
                      Container(
                        width: 6,
                        height: 6,
                        margin: const EdgeInsets.only(right: 4),
                        decoration: const BoxDecoration(
                          color: Colors.greenAccent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    Expanded(
                      child: Text(
                        player.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (player.isMonarch)
                      Draggable<int>(
                        data: player.index,
                        onDragStarted: onLongPressEnd,
                        feedback: const MonarchDragFeedback(),
                        childWhenDragging: const Opacity(
                          opacity: 0.35,
                          child: _OpponentMonarchBadge(),
                        ),
                        child: const _OpponentMonarchBadge(),
                      ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${player.life}',
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        height: 1.05,
                      ),
                    ),
                    if (player.poison > 0 ||
                        player.maxCommanderDamage > 0) ...[
                      const SizedBox(width: 5),
                      Text(
                        [
                          if (player.poison > 0) '☠${player.poison}',
                          if (player.maxCommanderDamage > 0)
                            '⚔${player.maxCommanderDamage}',
                        ].join(' '),
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.white70,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
                if (player.damageDealtToSelf > 0)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpenCommanderDamage,
                    child: Container(
                      key: ValueKey('opponent_cmdr_pill_${player.index}'),
                      width: double.infinity,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (player.damageDealtToSelf >= 21
                                ? Colors.redAccent
                                : AppTheme.accent)
                            .withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: player.damageDealtToSelf >= 21
                              ? Colors.redAccent
                              : AppTheme.accent.withValues(alpha: 0.85),
                        ),
                      ),
                      child: Text(
                        '⚔️ Cmdr ${player.damageDealtToSelf}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: player.damageDealtToSelf >= 21
                              ? Colors.redAccent
                              : AppTheme.accent,
                        ),
                      ),
                    ),
                  ),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: player.hasCommander
                        ? Colors.black.withValues(alpha: 0.36)
                        : Colors.black.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: player.hasCommander
                          ? AppTheme.accent.withValues(alpha: 0.45)
                          : Colors.white12,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        size: 11,
                        color: player.hasCommander
                            ? AppTheme.accent
                            : Colors.white54,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          player.hasCommander
                              ? player.commanderName!
                              : 'Segurar: Cmdr',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: player.hasCommander
                                ? AppTheme.foreground
                                : Colors.white60,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TriggerFlagsBar extends StatelessWidget {
  const _TriggerFlagsBar({
    required this.flags,
    required this.onToggle,
    required this.onAdd,
    required this.onRemove,
  });

  final List<TriggerFlag> flags;
  final ValueChanged<String> onToggle;
  final VoidCallback onAdd;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final flag in flags)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _TriggerChip(
                          flag: flag,
                          onTap: () => onToggle(flag.id),
                          onDelete: flag.isCustom
                              ? () => onRemove(flag.id)
                              : null,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 6),
            ActionChip(
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: AppTheme.surface,
              side: BorderSide(color: AppTheme.accent.withValues(alpha: 0.4)),
              avatar: const Icon(Icons.add, size: 16, color: AppTheme.accent),
              label: const Text(
                'Trigger',
                style: TextStyle(
                  fontSize: 12,
                  color: AppTheme.accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
              onPressed: onAdd,
            ),
          ],
        ),
      ),
    );
  }
}

class _TriggerChip extends StatelessWidget {
  const _TriggerChip({
    required this.flag,
    required this.onTap,
    this.onDelete,
  });

  final TriggerFlag flag;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final active = flag.active;
    return GestureDetector(
      onLongPress: onDelete,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        decoration: BoxDecoration(
          color: active
              ? AppTheme.accent.withValues(alpha: 0.24)
              : AppTheme.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? AppTheme.accent : Colors.white12,
            width: active ? 1.6 : 1,
          ),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: AppTheme.accent.withValues(alpha: 0.35),
                    blurRadius: 8,
                    spreadRadius: 0.5,
                  ),
                ]
              : null,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  triggerFlagIcon(flag.id),
                  size: 14,
                  color: active ? AppTheme.accent : AppTheme.muted,
                ),
                const SizedBox(width: 5),
                Text(
                  flag.label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? AppTheme.accent : AppTheme.foreground,
                  ),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 4),
                  GestureDetector(
                    onTap: onDelete,
                    child: Icon(
                      Icons.close,
                      size: 13,
                      color: active ? AppTheme.accent : AppTheme.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HotkeysBar extends StatelessWidget {
  const _HotkeysBar({
    required this.hotkeys,
    required this.onTrigger,
    required this.onEdit,
  });

  final List<CompanionHotkey> hotkeys;
  final ValueChanged<int> onTrigger;
  final ValueChanged<int> onEdit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      decoration: BoxDecoration(
        color: AppTheme.background,
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < hotkeys.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(
              child: _HotkeySlotButton(
                hotkey: hotkeys[i],
                onTap: () => onTrigger(i),
                onEdit: () => onEdit(i),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _HotkeySlotButton extends StatelessWidget {
  const _HotkeySlotButton({
    required this.hotkey,
    required this.onTap,
    required this.onEdit,
  });

  final CompanionHotkey hotkey;
  final VoidCallback onTap;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        onLongPress: onEdit,
        splashColor: AppTheme.accent.withValues(alpha: 0.2),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 7, 4, 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppTheme.accent.withValues(alpha: 0.32),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hotkey.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.foreground,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      hotkey.summaryText(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.w600,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: onEdit,
                child: const Padding(
                  padding: EdgeInsets.all(4),
                  child: Icon(
                    Icons.edit_outlined,
                    size: 14,
                    color: AppTheme.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen translucent overlay displayed while holding an opponent card.
class CommanderPeekOverlay extends StatelessWidget {
  const CommanderPeekOverlay({
    super.key,
    required this.player,
  });

  final CompanionPlayerViewData player;

  @override
  Widget build(BuildContext context) {
    final imageUri = player.commanderImageUri;
    final hasImage = imageUri != null && imageUri.trim().isNotEmpty;

    return Positioned.fill(
      child: IgnorePointer(
        child: ColoredBox(
          color: Colors.black.withValues(alpha: 0.80),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.65),
                      ),
                    ),
                    child: Text(
                      'Comandante de ${player.name}',
                      style: const TextStyle(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 290,
                      maxHeight: 410,
                    ),
                    child: AspectRatio(
                      aspectRatio: 63 / 88,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: hasImage
                            ? Image.network(
                                imageUri,
                                fit: BoxFit.contain,
                                loadingBuilder: (context, child, progress) {
                                  if (progress == null) return child;
                                  return _FallbackCommanderFrame(
                                    player: player,
                                    loading: true,
                                  );
                                },
                                errorBuilder: (_, __, ___) =>
                                    _FallbackCommanderFrame(player: player),
                              )
                            : _FallbackCommanderFrame(player: player),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Solte para fechar',
                    style: TextStyle(
                      color: AppTheme.muted,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FallbackCommanderFrame extends StatelessWidget {
  const _FallbackCommanderFrame({
    required this.player,
    this.loading = false,
  });

  final CompanionPlayerViewData player;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final name = player.hasCommander
        ? player.commanderName!
        : 'Comandante não definido';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            player.color,
            AppTheme.surface,
            AppTheme.background,
          ],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppTheme.accent,
          width: 2.5,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (loading)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: CircularProgressIndicator(color: AppTheme.accent),
            )
          else
            const Icon(
              Icons.shield,
              size: 54,
              color: AppTheme.accent,
            ),
          const SizedBox(height: 14),
          Text(
            name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: AppTheme.foreground,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            player.hasCommander
                ? (loading
                      ? 'Carregando carta oficial...'
                      : 'Imagem indisponível offline')
                : 'Toque em Deck / Cmdr para escolher a carta',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppTheme.muted,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }
}

/// Dialog for customizing one of the 3 Companion View hotkeys.
Future<CompanionHotkey?> showHotkeyEditorDialog(
  BuildContext context, {
  required int slotIndex,
  required CompanionHotkey initial,
}) => showDialog<CompanionHotkey>(
  context: context,
  builder: (ctx) => _HotkeyEditorDialog(
    slotIndex: slotIndex,
    initial: initial,
  ),
);

class _HotkeyEditorDialog extends StatefulWidget {
  const _HotkeyEditorDialog({
    required this.slotIndex,
    required this.initial,
  });

  final int slotIndex;
  final CompanionHotkey initial;

  @override
  State<_HotkeyEditorDialog> createState() => _HotkeyEditorDialogState();
}

class _HotkeyEditorDialogState extends State<_HotkeyEditorDialog> {
  late final TextEditingController _labelCtrl;
  late int _selfDelta;
  late int _opponentsDelta;
  late bool _drainPerOpponent;

  @override
  void initState() {
    super.initState();
    _labelCtrl = TextEditingController(text: widget.initial.label);
    _selfDelta = widget.initial.selfDelta;
    _opponentsDelta = widget.initial.opponentsDelta;
    _drainPerOpponent = widget.initial.drainPerOpponent;
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: Text('Editar Atalho ${widget.slotIndex + 1}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Modelos rápidos',
              style: TextStyle(color: AppTheme.muted, fontSize: 12),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final preset in CompanionHotkey.presets)
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      preset.label,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onPressed: () {
                      _labelCtrl.text = preset.label;
                      setState(() {
                        _selfDelta = preset.selfDelta;
                        _opponentsDelta = preset.opponentsDelta;
                        _drainPerOpponent = preset.drainPerOpponent;
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _labelCtrl,
              maxLength: 22,
              decoration: const InputDecoration(
                labelText: 'Rótulo do atalho',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            _DeltaStepperRow(
              label: 'Delta em você',
              value: _selfDelta,
              onChanged: (v) => setState(() => _selfDelta = v),
            ),
            const SizedBox(height: 6),
            _DeltaStepperRow(
              label: 'Delta nos oponentes',
              value: _opponentsDelta,
              onChanged: (v) => setState(() => _opponentsDelta = v),
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Multiplicar por oponentes',
                style: TextStyle(fontSize: 14),
              ),
              subtitle: const Text(
                'Ex.: +1 para cada oponente drenado',
                style: TextStyle(fontSize: 12, color: AppTheme.muted),
              ),
              value: _drainPerOpponent,
              onChanged: (v) => setState(() => _drainPerOpponent = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            CompanionHotkey.defaults[widget.slotIndex],
          ),
          child: const Text('Padrão'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final cleanLabel = _labelCtrl.text.trim();
            Navigator.pop(
              context,
              CompanionHotkey(
                label: cleanLabel.isEmpty
                    ? 'Atalho ${widget.slotIndex + 1}'
                    : cleanLabel,
                selfDelta: _selfDelta,
                opponentsDelta: _opponentsDelta,
                drainPerOpponent: _drainPerOpponent,
              ),
            );
          },
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}

class _DeltaStepperRow extends StatelessWidget {
  const _DeltaStepperRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final display = value > 0 ? '+$value' : '$value';
    return Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(fontSize: 13.5)),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: value <= -20 ? null : () => onChanged(value - 1),
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        SizedBox(
          width: 34,
          child: Text(
            display,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: value > 0
                  ? Colors.greenAccent
                  : value < 0
                  ? Colors.redAccent
                  : AppTheme.foreground,
            ),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: value >= 20 ? null : () => onChanged(value + 1),
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
      ],
    );
  }
}

/// Dialog for adding a custom trigger reminder chip.
Future<String?> showAddTriggerFlagDialog(BuildContext context) =>
    showDialog<String>(
      context: context,
      builder: (_) => const _AddTriggerFlagDialog(),
    );

class _AddTriggerFlagDialog extends StatefulWidget {
  const _AddTriggerFlagDialog();

  @override
  State<_AddTriggerFlagDialog> createState() => _AddTriggerFlagDialogState();
}

class _AddTriggerFlagDialogState extends State<_AddTriggerFlagDialog> {
  final TextEditingController _ctrl = TextEditingController();
  static const _suggestions = [
    'Rhystic',
    'Ring',
    'Smothering',
    'Monarca',
    'Trigger',
  ];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text('Novo lembrete de trigger'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in _suggestions)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(s),
                  onPressed: () => Navigator.pop(context, s),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ctrl,
            autofocus: true,
            maxLength: 20,
            decoration: const InputDecoration(
              labelText: 'Nome do lembrete',
              hintText: 'Ex: Rhystic Study',
            ),
            onSubmitted: (v) {
              final clean = v.trim();
              if (clean.isNotEmpty) Navigator.pop(context, clean);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () {
            final clean = _ctrl.text.trim();
            if (clean.isNotEmpty) Navigator.pop(context, clean);
          },
          child: const Text('Adicionar'),
        ),
      ],
    );
  }
}
