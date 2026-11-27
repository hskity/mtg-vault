import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../recognition/screen_awake.dart';

class LifeCounterScreen extends StatefulWidget {
  const LifeCounterScreen({super.key});

  @override
  State<LifeCounterScreen> createState() => _LifeCounterScreenState();
}

class _LifeCounterScreenState extends State<LifeCounterScreen> {
  static const _playerColors = [
    Color(0xFF1F4E5F),
    Color(0xFF5C2B29),
    Color(0xFF2D4F2E),
    Color(0xFF4A355C),
    Color(0xFF5C4B24),
    Color(0xFF2B3E5C),
  ];

  int _playerCount = 4;
  int _startingLife = 40;
  int? _monarchIndex;
  int? _startingPlayer;
  late List<_PlayerState> _players;
  final _random = Random();
  final _awake = ScreenAwake();

  @override
  void initState() {
    super.initState();
    _resetGame(keepCount: true);
    _awake.enable();
  }

  @override
  void dispose() {
    _awake.disable();
    super.dispose();
  }

  void _resetGame({bool keepCount = true}) {
    if (!keepCount) {
      _playerCount = 4;
    }
    _monarchIndex = null;
    _startingPlayer = null;
    _players = List.generate(
      _playerCount,
      (i) => _PlayerState(
        name: 'Jogador ${i + 1}',
        life: _startingLife,
        color: _playerColors[i % _playerColors.length],
        commanderDamage: {
          for (var j = 0; j < _playerCount; j++)
            if (j != i) j: 0,
        },
      ),
    );
    setState(() {});
  }

  void _changeLife(int index, int delta) {
    setState(() {
      _players[index].life += delta;
      _players[index].lastDelta += delta;
    });
  }

  Future<void> _openDiceAndTools() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.casino_outlined),
              title: const Text('Sortear jogador inicial'),
              onTap: () => Navigator.pop(context, 'first'),
            ),
            ListTile(
              leading: const Icon(Icons.looks_6_outlined),
              title: const Text('Rolar D20'),
              onTap: () => Navigator.pop(context, 'd20'),
            ),
            ListTile(
              leading: const Icon(Icons.monetization_on_outlined),
              title: const Text('Cara ou Coroa'),
              onTap: () => Navigator.pop(context, 'coin'),
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.people_outline),
              title: Text('Jogadores: $_playerCount'),
              subtitle: const Text('Toque para escolher 2, 3, 4, 5 ou 6'),
              onTap: () => Navigator.pop(context, 'players'),
            ),
            ListTile(
              leading: const Icon(Icons.favorite_border),
              title: Text('Vida inicial: $_startingLife'),
              subtitle: const Text('Alternar entre 40 (Commander), 30 e 20'),
              onTap: () => Navigator.pop(context, 'life'),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('Reiniciar partida'),
              onTap: () => Navigator.pop(context, 'reset'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;

    switch (result) {
      case 'first':
        final chosen = _random.nextInt(_playerCount);
        setState(() => _startingPlayer = chosen);
        _showBanner('${_players[chosen].name} começa jogando!');
      case 'd20':
        final roll = _random.nextInt(20) + 1;
        _showBanner('D20: $roll');
      case 'coin':
        final flip = _random.nextBool() ? 'Cara' : 'Coroa';
        _showBanner('Moeda: $flip');
      case 'players':
        await _pickPlayerCount();
      case 'life':
        setState(() {
          _startingLife = switch (_startingLife) {
            40 => 20,
            20 => 30,
            _ => 40,
          };
          _resetGame();
        });
      case 'reset':
        _resetGame();
    }
  }

  Future<void> _pickPlayerCount() async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Número de jogadores'),
        children: [
          for (final count in [2, 3, 4, 5, 6])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, count),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text('$count jogadores'),
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _playerCount = chosen;
        _resetGame();
      });
    }
  }

  Future<void> _openPlayerCounters(int index) async {
    final nameController = TextEditingController(text: _players[index].name);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final player = _players[index];
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameController,
                      decoration: const InputDecoration(labelText: 'Nome'),
                      onChanged: (v) {
                        if (v.trim().isNotEmpty) {
                          setState(() => player.name = v.trim());
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _CounterStepper(
                          label: 'Veneno',
                          value: player.poison,
                          dangerAt: 10,
                          onChanged: (v) {
                            setState(() => player.poison = v);
                            update(() {});
                          },
                        ),
                        _CounterStepper(
                          label: 'Taxa Cmdr',
                          value: player.commanderTax,
                          step: 2,
                          onChanged: (v) {
                            setState(() => player.commanderTax = v);
                            update(() {});
                          },
                        ),
                        _CounterStepper(
                          label: 'Energia',
                          value: player.energy,
                          onChanged: (v) {
                            setState(() => player.energy = v);
                            update(() {});
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Monarca'),
                      value: _monarchIndex == index,
                      onChanged: (val) {
                        setState(() => _monarchIndex = val ? index : null);
                        update(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Dano de Comandante recebido (21 = letal)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    for (final entry in player.commanderDamage.entries)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(_players[entry.key].name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              onPressed: entry.value <= 0
                                  ? null
                                  : () {
                                      setState(() {
                                        player.commanderDamage[entry.key] =
                                            entry.value - 1;
                                        player.life += 1;
                                      });
                                      update(() {});
                                    },
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text(
                              '${entry.value}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: entry.value >= 21
                                    ? Colors.redAccent
                                    : AppTheme.foreground,
                              ),
                            ),
                            IconButton(
                              onPressed: () {
                                setState(() {
                                  player.commanderDamage[entry.key] =
                                      entry.value + 1;
                                  player.life -= 1;
                                });
                                update(() {});
                              },
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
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
    nameController.dispose();
  }

  void _showBanner(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topCount = _playerCount ~/ 2;
    final bottomCount = _playerCount - topCount;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                if (topCount > 0)
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 0; i < topCount; i++)
                          Expanded(
                            child: RotatedBox(
                              quarterTurns: 2,
                              child: _PlayerQuadrant(
                                state: _players[i],
                                isMonarch: _monarchIndex == i,
                                isStarting: _startingPlayer == i,
                                onDelta: (d) => _changeLife(i, d),
                                onOpenCounters: () => _openPlayerCounters(i),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      for (var i = topCount; i < topCount + bottomCount; i++)
                        Expanded(
                          child: _PlayerQuadrant(
                            state: _players[i],
                            isMonarch: _monarchIndex == i,
                            isStarting: _startingPlayer == i,
                            onDelta: (d) => _changeLife(i, d),
                            onOpenCounters: () => _openPlayerCounters(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            Positioned(
              top: 8,
              left: 8,
              child: IconButton.filledTonal(
                tooltip: 'Voltar',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back),
              ),
            ),
            Center(
              child: FloatingActionButton(
                heroTag: 'lifetap_center',
                backgroundColor: AppTheme.background,
                foregroundColor: AppTheme.accent,
                onPressed: _openDiceAndTools,
                child: const Icon(Icons.casino),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerState {
  _PlayerState({
    required this.name,
    required this.life,
    required this.color,
    required this.commanderDamage,
  });

  String name;
  int life;
  int lastDelta = 0;
  int poison = 0;
  int commanderTax = 0;
  int energy = 0;
  final Color color;
  final Map<int, int> commanderDamage;
}

class _PlayerQuadrant extends StatelessWidget {
  const _PlayerQuadrant({
    required this.state,
    required this.isMonarch,
    required this.isStarting,
    required this.onDelta,
    required this.onOpenCounters,
  });

  final _PlayerState state;
  final bool isMonarch;
  final bool isStarting;
  final ValueChanged<int> onDelta;
  final VoidCallback onOpenCounters;

  @override
  Widget build(BuildContext context) {
    final maxCmdr = state.commanderDamage.values.fold<int>(
      0,
      (a, b) => a > b ? a : b,
    );
    final lethal = state.life <= 0 || state.poison >= 10 || maxCmdr >= 21;

    return Container(
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: lethal ? const Color(0xFF2A1414) : state.color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isMonarch
              ? AppTheme.accent
              : Colors.white.withValues(alpha: 0.14),
          width: isMonarch ? 2.5 : 1,
        ),
      ),
      child: Stack(
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(18),
                  ),
                  onTap: () => onDelta(-1),
                  onLongPress: () => onDelta(-5),
                  child: const Center(
                    child: Icon(Icons.remove, size: 32, color: Colors.white70),
                  ),
                ),
              ),
              Expanded(
                child: InkWell(
                  borderRadius: const BorderRadius.horizontal(
                    right: Radius.circular(18),
                  ),
                  onTap: () => onDelta(1),
                  onLongPress: () => onDelta(5),
                  child: const Center(
                    child: Icon(Icons.add, size: 32, color: Colors.white70),
                  ),
                ),
              ),
            ],
          ),
          IgnorePointer(
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${state.life}',
                  style: const TextStyle(
                    fontSize: 64,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 8,
            left: 12,
            right: 12,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isStarting)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Icon(Icons.star, size: 14, color: AppTheme.accent),
                  ),
                if (isMonarch)
                  const Padding(
                    padding: EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.workspace_premium,
                      size: 16,
                      color: AppTheme.accent,
                    ),
                  ),
                Flexible(
                  child: Text(
                    state.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 6,
            left: 10,
            right: 10,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    if (state.poison > 0) _MiniBadge('☣ ${state.poison}'),
                    if (state.commanderTax > 0)
                      _MiniBadge('Tax +${state.commanderTax}'),
                    if (maxCmdr > 0) _MiniBadge('Cmdr $maxCmdr'),
                  ],
                ),
                IconButton(
                  tooltip: 'Contadores e dano de comandante',
                  onPressed: onOpenCounters,
                  icon: const Icon(
                    Icons.tune,
                    size: 18,
                    color: Colors.white70,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black38,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }
}

class _CounterStepper extends StatelessWidget {
  const _CounterStepper({
    required this.label,
    required this.value,
    required this.onChanged,
    this.step = 1,
    this.dangerAt,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final int step;
  final int? dangerAt;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: value <= 0 ? null : () => onChanged(value - step),
              icon: const Icon(Icons.remove, size: 18),
            ),
            Text(
              '$value',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: dangerAt != null && value >= dangerAt!
                    ? Colors.redAccent
                    : AppTheme.foreground,
              ),
            ),
            IconButton(
              onPressed: () => onChanged(value + step),
              icon: const Icon(Icons.add, size: 18),
            ),
          ],
        ),
      ],
    );
  }
}
