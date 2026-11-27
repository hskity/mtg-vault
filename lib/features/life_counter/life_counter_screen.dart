import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../domain/deck.dart';
import '../../domain/match_record.dart';
import '../../recognition/screen_awake.dart';

enum TableLayoutMode {
  opposed('Frente a frente (180°)'),
  sameSide('Todos de frente (0°)'),
  aroundTable('Mesa redonda (laterais)');

  const TableLayoutMode(this.label);
  final String label;
}

class LifeCounterScreen extends StatefulWidget {
  const LifeCounterScreen({super.key, this.store});
  final CollectionStore? store;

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
  TableLayoutMode _layoutMode = TableLayoutMode.opposed;
  int? _monarchIndex;
  int? _startingPlayer;
  int? _rouletteIndex;
  bool _rollingFirst = false;
  bool _promptedEnd = false;
  DateTime _matchStartedAt = DateTime.now().toUtc();
  late List<_PlayerState> _players;
  final _random = Random();

  @override
  void initState() {
    super.initState();
    _resetGame();
    ScreenAwake.setEnabled(true);
  }

  @override
  void dispose() {
    _rollingFirst = false;
    for (final p in _players) {
      p.deltaTimer?.cancel();
    }
    ScreenAwake.setEnabled(false);
    super.dispose();
  }

  void _resetGame() {
    _monarchIndex = null;
    _startingPlayer = null;
    _rouletteIndex = null;
    _promptedEnd = false;
    _matchStartedAt = DateTime.now().toUtc();
    _players = List.generate(
      _playerCount,
      (i) => _PlayerState(
        name: 'Jogador ${i + 1}',
        life: _startingLife,
        color: _playerColors[i % _playerColors.length],
        commanderDamage: {for (var j = 0; j < _playerCount; j++) j: 0},
        partnerDamage: {for (var j = 0; j < _playerCount; j++) j: 0},
      ),
    );
    setState(() {});
  }

  void _changeLife(int index, int delta) {
    setState(() {
      final player = _players[index];
      player.life += delta;
      player.recentDelta += delta;
      player.deltaTimer?.cancel();
      player.deltaTimer = Timer(const Duration(milliseconds: 1800), () {
        if (mounted) {
          setState(() => player.recentDelta = 0);
        }
      });
    });
    _checkAutoMatchEnd();
  }

  bool _isLethal(_PlayerState p) {
    final maxCmdr = [
      ...p.commanderDamage.values,
      ...p.partnerDamage.values,
    ].fold<int>(0, (a, b) => a > b ? a : b);
    return p.life <= 0 || p.poison >= 10 || maxCmdr >= 21;
  }

  void _checkAutoMatchEnd() {
    if (_promptedEnd || widget.store == null) return;
    final alive = [
      for (var i = 0; i < _players.length; i++)
        if (!_isLethal(_players[i])) i,
    ];
    if (alive.length == 1 && _players.length >= 2) {
      _promptedEnd = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text(
              'Partida finalizada! ${_players[alive.single].name} venceu. Deseja salvar?',
            ),
            action: SnackBarAction(
              label: 'Salvar partida',
              onPressed: () => _openSaveMatchSheet(suggestedWinner: alive.single),
            ),
          ),
        );
      });
    }
  }

  Future<void> _openSaveMatchSheet({int? suggestedWinner}) async {
    final store = widget.store;
    if (store == null) return;
    final decks = await store.decks();
    if (!mounted) return;

    var winnerIndex = suggestedWinner ?? 0;
    var winType = WinType.combat;
    Deck? selectedDeck = decks.firstOrNull;
    final notes = TextEditingController();
    final commanders = [for (var i = 0; i < _players.length; i++) ''];
    var saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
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
                  Text(
                    'Salvar partida no histórico',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    initialValue: winnerIndex,
                    decoration: const InputDecoration(labelText: 'Vencedor'),
                    items: [
                      for (var i = 0; i < _players.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(_players[i].name),
                        ),
                    ],
                    onChanged: (v) => update(() => winnerIndex = v!),
                  ),
                  const SizedBox(height: 10),
                  const Text('Tipo de vitória'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final wt in WinType.values)
                        ChoiceChip(
                          label: Text(wt.label),
                          selected: winType == wt,
                          onSelected: (_) => update(() => winType = wt),
                        ),
                    ],
                  ),
                  if (decks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int?>(
                      initialValue: selectedDeck?.id,
                      decoration: const InputDecoration(
                        labelText: 'Seu deck (salva edição vinculada)',
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Não vincular deck'),
                        ),
                        for (final d in decks)
                          DropdownMenuItem<int?>(
                            value: d.id,
                            child: Text(d.name),
                          ),
                      ],
                      onChanged: (id) => update(
                        () => selectedDeck = id == null
                            ? null
                            : decks.firstWhere((d) => d.id == id),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (var i = 0; i < _players.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: TextField(
                        decoration: InputDecoration(
                          labelText: 'Comandante de ${_players[i].name} (opcional)',
                          isDense: true,
                        ),
                        onChanged: (v) => commanders[i] = v.trim(),
                      ),
                    ),
                  TextField(
                    controller: notes,
                    decoration: const InputDecoration(
                      labelText: 'Nota da partida (opcional)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            update(() => saving = true);
                            final rev = selectedDeck == null
                                ? null
                                : await store.ensureDeckRevision(
                                    selectedDeck!.id!,
                                  );
                            final now = DateTime.now().toUtc();
                            final duration = now
                                .difference(_matchStartedAt)
                                .inSeconds
                                .clamp(0, 86400);
                            await store.saveMatch(
                              MatchRecord(
                                deckId: selectedDeck?.id,
                                revisionId: rev?.id,
                                playedAt: now,
                                durationSeconds: duration,
                                winnerName: winType == WinType.draw
                                    ? ''
                                    : _players[winnerIndex].name,
                                winType: winType,
                                playerCount: _players.length,
                                participants: [
                                  for (var i = 0; i < _players.length; i++)
                                    MatchParticipant(
                                      name: _players[i].name,
                                      commander: commanders[i],
                                      deckName: i == 0 && selectedDeck != null
                                          ? selectedDeck!.name
                                          : '',
                                      isWinner: winType != WinType.draw &&
                                          i == winnerIndex,
                                      isSelf: i == 0,
                                    ),
                                ],
                                notes: notes.text.trim(),
                                updatedAt: now,
                              ),
                            );
                            if (context.mounted) {
                              Navigator.pop(context);
                              _showBanner('Partida salva no histórico!');
                            }
                          },
                    child: const Text('Salvar partida'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    notes.dispose();
  }

  Future<void> _animateFirstPlayer() async {
    if (_rollingFirst) return;
    setState(() {
      _rollingFirst = true;
      _startingPlayer = null;
    });
    final winner = _random.nextInt(_playerCount);
    final totalSteps = 12 + _random.nextInt(5);
    var current = _random.nextInt(_playerCount);
    for (var step = 0; step < totalSteps; step++) {
      if (!mounted || !_rollingFirst) return;
      current = (step == totalSteps - 1) ? winner : (current + 1) % _playerCount;
      setState(() => _rouletteIndex = current);
      final delayMs = 55 + (step * step * 1.4).round();
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    if (!mounted) return;
    setState(() {
      _rouletteIndex = null;
      _startingPlayer = winner;
      _rollingFirst = false;
    });
    _showBanner('${_players[winner].name} começa jogando!');
  }

  Future<void> _openDiceAndTools() async {
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.casino_outlined),
                title: const Text('Sortear jogador inicial (animado)'),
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
                title: Text('Quantidade de jogadores: $_playerCount'),
                subtitle: const Text('Escolha de 2 até 6 jogadores'),
                onTap: () => Navigator.pop(context, 'players'),
              ),
              ListTile(
                leading: const Icon(Icons.grid_view_outlined),
                title: Text('Layout da mesa: ${_layoutMode.label}'),
                subtitle: const Text('Mudar orientação dos quadrantes'),
                onTap: () => Navigator.pop(context, 'layout'),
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
              if (widget.store != null)
                ListTile(
                  leading: const Icon(Icons.emoji_events_outlined),
                  title: const Text('Encerrar e salvar partida'),
                  onTap: () => Navigator.pop(context, 'save_match'),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;

    switch (result) {
      case 'first':
        await _animateFirstPlayer();
      case 'd20':
        final roll = _random.nextInt(20) + 1;
        _showBanner('D20: $roll');
      case 'coin':
        final flip = _random.nextBool() ? 'Cara' : 'Coroa';
        _showBanner('Moeda: $flip');
      case 'players':
        await _pickPlayerCount();
      case 'layout':
        await _pickLayoutMode();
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
      case 'save_match':
        await _openSaveMatchSheet();
    }
  }

  Future<void> _pickPlayerCount() async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Número de jogadores (máx. 6)'),
        children: [
          for (final count in [2, 3, 4, 5, 6])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, count),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('$count jogadores'),
                    if (count == _playerCount)
                      const Icon(Icons.check, color: AppTheme.accent, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _playerCount = chosen.clamp(2, 6);
        _resetGame();
      });
    }
  }

  Future<void> _pickLayoutMode() async {
    final chosen = await showDialog<TableLayoutMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Layout da mesa'),
        children: [
          for (final mode in TableLayoutMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, mode),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Text(mode.label)),
                    if (mode == _layoutMode)
                      const Icon(Icons.check, color: AppTheme.accent, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() => _layoutMode = chosen);
    }
  }

  Future<void> _renamePlayer(int index) async {
    final controller = TextEditingController(text: _players[index].name);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Alterar nome do jogador'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          decoration: const InputDecoration(labelText: 'Nome'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Salvar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved != null && saved.isNotEmpty && mounted) {
      setState(() => _players[index].name = saved);
    }
  }

  Future<void> _openManaPool(int index) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final player = _players[index];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Reserva de Mana — ${player.name}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            for (final key in player.manaPool.keys) {
                              player.manaPool[key] = 0;
                            }
                          });
                          update(() {});
                        },
                        child: const Text('Zerar'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final code in ['W', 'U', 'B', 'R', 'G', 'C'])
                        _ManaPoolTile(
                          code: code,
                          value: player.manaPool[code] ?? 0,
                          onDelta: (d) {
                            final next = (player.manaPool[code] ?? 0) + d;
                            if (next < 0) return;
                            setState(() => player.manaPool[code] = next);
                            update(() {});
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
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
                      maxLength: 24,
                      decoration: const InputDecoration(
                        labelText: 'Nome do jogador',
                      ),
                      onChanged: (v) {
                        if (v.trim().isNotEmpty) {
                          setState(() => player.name = v.trim());
                        }
                      },
                    ),
                    const SizedBox(height: 8),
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
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Monarca'),
                      secondary: const Icon(
                        Icons.workspace_premium,
                        color: AppTheme.accent,
                      ),
                      value: _monarchIndex == index,
                      onChanged: (val) {
                        setState(() => _monarchIndex = val ? index : null);
                        update(() {});
                      },
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Comandante com Parceiro (Partner)'),
                      subtitle: const Text(
                        'Habilita 2º marcador de dano de comandante',
                      ),
                      value: player.hasPartner,
                      onChanged: (val) {
                        setState(() => player.hasPartner = val);
                        update(() {});
                      },
                    ),
                    const Divider(),
                    Text(
                      'Dano de Comandante recebido (21 = letal)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    for (var attacker = 0; attacker < _playerCount; attacker++)
                      _CommanderDamageRow(
                        label: attacker == index
                            ? '${_players[attacker].name} (Você mesmo)'
                            : _players[attacker].name,
                        isSelf: attacker == index,
                        showPartner: _players[attacker].hasPartner ||
                            (player.partnerDamage[attacker] ?? 0) > 0,
                        damage: player.commanderDamage[attacker] ?? 0,
                        partnerDamage: player.partnerDamage[attacker] ?? 0,
                        onDelta: (d) {
                          final current = player.commanderDamage[attacker] ?? 0;
                          if (current + d < 0) return;
                          setState(() {
                            player.commanderDamage[attacker] = current + d;
                            player.life -= d;
                          });
                          update(() {});
                        },
                        onPartnerDelta: (d) {
                          final current = player.partnerDamage[attacker] ?? 0;
                          if (current + d < 0) return;
                          setState(() {
                            player.partnerDamage[attacker] = current + d;
                            player.life -= d;
                          });
                          update(() {});
                        },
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

  int _quarterTurnsFor({
    required bool isTopRow,
    required int col,
    required int rowCount,
  }) {
    return switch (_layoutMode) {
      TableLayoutMode.sameSide => 0,
      TableLayoutMode.opposed => isTopRow ? 2 : 0,
      TableLayoutMode.aroundTable => rowCount == 1
          ? (col == 0 ? 1 : 3)
          : isTopRow
          ? (col == 0 ? 1 : 2)
          : (col == rowCount - 1 ? 3 : 0),
    };
  }

  @override
  Widget build(BuildContext context) {
    final topCount = _playerCount ~/ 2;
    final bottomCount = _playerCount - topCount;

    Widget buildPlayer(int idx, {required bool isTop, required int col, required int rowCount}) {
      return Expanded(
        child: RotatedBox(
          quarterTurns: _quarterTurnsFor(
            isTopRow: isTop,
            col: col,
            rowCount: rowCount,
          ),
          child: DragTarget<int>(
            onAcceptWithDetails: (_) {
              setState(() => _monarchIndex = idx);
            },
            builder: (context, candidateData, rejectedData) => _PlayerQuadrant(
              playerIndex: idx,
              state: _players[idx],
              isMonarch: _monarchIndex == idx,
              crownHover: candidateData.isNotEmpty,
              isStarting: _startingPlayer == idx,
              isRoulette: _rouletteIndex == idx,
              onDelta: (d) => _changeLife(idx, d),
              onRename: () => _renamePlayer(idx),
              onOpenMana: () => _openManaPool(idx),
              onClaimMonarch: () => setState(() {
                _monarchIndex = _monarchIndex == idx ? null : idx;
              }),
              onOpenCounters: () => _openPlayerCounters(idx),
            ),
          ),
        ),
      );
    }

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
                          buildPlayer(
                            i,
                            isTop: true,
                            col: i,
                            rowCount: topCount,
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Row(
                    children: [
                      for (var i = 0; i < bottomCount; i++)
                        buildPlayer(
                          topCount + i,
                          isTop: false,
                          col: i,
                          rowCount: bottomCount,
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
    required this.partnerDamage,
  });

  String name;
  int life;
  int recentDelta = 0;
  Timer? deltaTimer;
  int poison = 0;
  int commanderTax = 0;
  int energy = 0;
  bool hasPartner = false;
  final Color color;
  final Map<int, int> commanderDamage;
  final Map<int, int> partnerDamage;
  final Map<String, int> manaPool = {
    'W': 0,
    'U': 0,
    'B': 0,
    'R': 0,
    'G': 0,
    'C': 0,
  };
}

class _PlayerQuadrant extends StatefulWidget {
  const _PlayerQuadrant({
    required this.playerIndex,
    required this.state,
    required this.isMonarch,
    required this.crownHover,
    required this.isStarting,
    required this.isRoulette,
    required this.onDelta,
    required this.onRename,
    required this.onOpenMana,
    required this.onClaimMonarch,
    required this.onOpenCounters,
  });

  final int playerIndex;
  final _PlayerState state;
  final bool isMonarch;
  final bool crownHover;
  final bool isStarting;
  final bool isRoulette;
  final ValueChanged<int> onDelta;
  final VoidCallback onRename;
  final VoidCallback onOpenMana;
  final VoidCallback onClaimMonarch;
  final VoidCallback onOpenCounters;

  @override
  State<_PlayerQuadrant> createState() => _PlayerQuadrantState();
}

class _PlayerQuadrantState extends State<_PlayerQuadrant> {
  Timer? _repeatTimer;

  @override
  void dispose() {
    _repeatTimer?.cancel();
    super.dispose();
  }

  void _startHold(int step) {
    _repeatTimer?.cancel();
    widget.onDelta(step);
    _repeatTimer = Timer.periodic(
      const Duration(milliseconds: 520),
      (_) => widget.onDelta(step),
    );
  }

  void _stopHold() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final maxCmdr = [
      ...state.commanderDamage.values,
      ...state.partnerDamage.values,
    ].fold<int>(0, (a, b) => a > b ? a : b);
    final lethal = state.life <= 0 || state.poison >= 10 || maxCmdr >= 21;
    final totalMana = state.manaPool.values.fold<int>(0, (a, b) => a + b);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: widget.isRoulette
            ? AppTheme.accent.withValues(alpha: 0.38)
            : widget.crownHover
            ? AppTheme.accent.withValues(alpha: 0.25)
            : lethal
            ? const Color(0xFF2A1414)
            : state.color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (widget.isRoulette ||
                  widget.isStarting ||
                  widget.isMonarch ||
                  widget.crownHover)
              ? AppTheme.accent
              : Colors.white.withValues(alpha: 0.14),
          width: widget.isRoulette
              ? 3.5
              : (widget.isMonarch || widget.isStarting)
              ? 3
              : 1,
        ),
        boxShadow: widget.isMonarch
            ? [
                BoxShadow(
                  color: AppTheme.accent.withValues(alpha: 0.32),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: Stack(
        children: [
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onDelta(-1),
                  onLongPressStart: (_) => _startHold(-5),
                  onLongPressEnd: (_) => _stopHold(),
                  onLongPressCancel: _stopHold,
                  child: const Center(
                    child: Icon(Icons.remove, size: 32, color: Colors.white70),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onDelta(1),
                  onLongPressStart: (_) => _startHold(5),
                  onLongPressEnd: (_) => _stopHold(),
                  onLongPressCancel: _stopHold,
                  child: const Center(
                    child: Icon(Icons.add, size: 32, color: Colors.white70),
                  ),
                ),
              ),
            ],
          ),
          IgnorePointer(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (state.recentDelta != 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        state.recentDelta > 0
                            ? '+${state.recentDelta}'
                            : '${state.recentDelta}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: state.recentDelta > 0
                              ? Colors.greenAccent
                              : Colors.redAccent,
                        ),
                      ),
                    ),
                  FittedBox(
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
                ],
              ),
            ),
          ),
          Positioned(
            top: 6,
            left: 10,
            right: 10,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.isStarting)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.accent,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'COMEÇA',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.background,
                      ),
                    ),
                  ),
                if (widget.isMonarch)
                  Draggable<int>(
                    data: widget.playerIndex,
                    feedback: Material(
                      color: Colors.transparent,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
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
                    ),
                    child: Container(
                      margin: const EdgeInsets.only(right: 6),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.workspace_premium,
                            size: 14,
                            color: AppTheme.background,
                          ),
                          SizedBox(width: 3),
                          Text(
                            'MONARCA',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.background,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Flexible(
                  child: InkWell(
                    onTap: widget.onRename,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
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
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 4,
            left: 8,
            right: 8,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    children: [
                      if (state.poison > 0) _MiniBadge('☣ ${state.poison}'),
                      if (state.commanderTax > 0)
                        _MiniBadge('Tax +${state.commanderTax}'),
                      if (maxCmdr > 0) _MiniBadge('Cmdr $maxCmdr'),
                      if (totalMana > 0)
                        for (final e in state.manaPool.entries)
                          if (e.value > 0) _MiniBadge('${e.key}:${e.value}'),
                    ],
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Reserva de mana',
                      onPressed: widget.onOpenMana,
                      icon: Icon(
                        Icons.water_drop_outlined,
                        size: 18,
                        color: totalMana > 0 ? AppTheme.accent : Colors.white70,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Puxar / alternar Monarca',
                      onPressed: widget.onClaimMonarch,
                      icon: Icon(
                        Icons.workspace_premium,
                        size: 18,
                        color: widget.isMonarch
                            ? AppTheme.accent
                            : Colors.white54,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Contadores e dano de comandante',
                      onPressed: widget.onOpenCounters,
                      icon: const Icon(
                        Icons.tune,
                        size: 18,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CommanderDamageRow extends StatelessWidget {
  const _CommanderDamageRow({
    required this.label,
    required this.isSelf,
    required this.showPartner,
    required this.damage,
    required this.partnerDamage,
    required this.onDelta,
    required this.onPartnerDelta,
  });

  final String label;
  final bool isSelf;
  final bool showPartner;
  final int damage;
  final int partnerDamage;
  final ValueChanged<int> onDelta;
  final ValueChanged<int> onPartnerDelta;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isSelf
            ? AppTheme.accent.withValues(alpha: 0.14)
            : AppTheme.background.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
        border: isSelf
            ? Border.all(color: AppTheme.accent.withValues(alpha: 0.5))
            : null,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                isSelf ? Icons.person : Icons.shield_outlined,
                size: 16,
                color: isSelf ? AppTheme.accent : AppTheme.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: isSelf ? FontWeight.w700 : FontWeight.w500,
                    color: isSelf ? AppTheme.accent : AppTheme.foreground,
                  ),
                ),
              ),
              _SmallDamageStepper(value: damage, onDelta: onDelta),
            ],
          ),
          if (showPartner)
            Row(
              children: [
                const SizedBox(width: 22),
                Expanded(
                  child: Text(
                    'Parceiro',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                  ),
                ),
                _SmallDamageStepper(
                  value: partnerDamage,
                  onDelta: onPartnerDelta,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SmallDamageStepper extends StatelessWidget {
  const _SmallDamageStepper({required this.value, required this.onDelta});
  final int value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: value <= 0 ? null : () => onDelta(-1),
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        Text(
          '$value',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: value >= 21 ? Colors.redAccent : AppTheme.foreground,
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onDelta(1),
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
      ],
    );
  }
}

class _ManaPoolTile extends StatelessWidget {
  const _ManaPoolTile({
    required this.code,
    required this.value,
    required this.onDelta,
  });

  final String code;
  final int value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    final bg = switch (code) {
      'W' => const Color(0xFFF8F3D4),
      'U' => const Color(0xFF7CC4FA),
      'B' => const Color(0xFF9E8FB2),
      'R' => const Color(0xFFF27D65),
      'G' => const Color(0xFF7ED18C),
      _ => const Color(0xFFB0BEC5),
    };
    return Container(
      width: 100,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: value > 0 ? bg : Colors.white12,
          width: value > 0 ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: bg,
            child: Text(
              code,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: value <= 0 ? null : () => onDelta(-1),
                icon: const Icon(Icons.remove, size: 18),
              ),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: () => onDelta(1),
                icon: const Icon(Icons.add, size: 18),
              ),
            ],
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
