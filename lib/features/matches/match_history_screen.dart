import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/sync_client.dart';
import '../../domain/match_record.dart';

class MatchHistoryScreen extends StatefulWidget {
  const MatchHistoryScreen({super.key, required this.store, this.syncClient});
  final CollectionStore store;
  final SyncClient? syncClient;

  @override
  State<MatchHistoryScreen> createState() => _MatchHistoryScreenState();
}

class _MatchHistoryScreenState extends State<MatchHistoryScreen> {
  late final SyncClient _syncClient =
      widget.syncClient ?? SyncClient(store: widget.store);
  List<MatchRecord> _matches = [];
  Map<int, DeckRevision> _revisions = {};
  int _viewMode = 0;
  bool _loading = true;
  bool _autoSynced = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    unawaited(_syncInBackground());
  }

  Future<void> _syncInBackground({bool force = false}) async {
    final summary = await _syncClient.tryAutoSync(force: force);
    if (summary == null || !mounted) return;
    await _load(showLoading: false);
    if (!mounted) return;
    setState(() => _autoSynced = true);
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final matches = await widget.store.matches();
      final revs = await widget.store.deckRevisions();
      if (!mounted) return;
      setState(() {
        _matches = matches;
        _revisions = {
          for (final r in revs)
            if (r.id != null) r.id!: r,
        };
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

  Future<void> _openMatchDetails(MatchRecord initial) async {
    var winner = initial.winnerName;
    var winType = initial.winType;
    final notes = TextEditingController(text: initial.notes);
    final participants = initial.participants.toList();
    final revision = initial.revisionId == null
        ? null
        : _revisions[initial.revisionId!];

    DeckRevisionDiff? diffWithCurrent;
    if (revision != null && revision.deckId != null) {
      final currentDeck = await widget.store.findDeck(revision.deckId!);
      if (currentDeck != null) {
        final currentCards = await widget.store.deckCards(currentDeck.id!);
        final currentText = DeckRevision.compactCardsText(currentCards);
        diffWithCurrent = DeckRevision.diff(revision.cardsText, currentText);
      }
    }
    if (!mounted) {
      notes.dispose();
      return;
    }

    var mutated = false;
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
                    'Detalhes da Partida',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  if (participants.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: participants.any((p) => p.name == winner)
                          ? winner
                          : participants.first.name,
                      decoration: const InputDecoration(labelText: 'Vencedor'),
                      items: participants
                          .map(
                            (p) => DropdownMenuItem(
                              value: p.name,
                              child: Text(p.name),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => update(() => winner = v!),
                    ),
                  const SizedBox(height: 10),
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
                  const SizedBox(height: 10),
                  TextField(
                    controller: notes,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Anotações da partida',
                    ),
                  ),
                  if (participants.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      'Jogadores e Comandantes',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    for (var i = 0; i < participants.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: TextFormField(
                          initialValue: participants[i].commander,
                          decoration: InputDecoration(
                            labelText:
                                '${participants[i].name}${participants[i].deckName.isNotEmpty ? ' (${participants[i].deckName})' : ''}',
                            hintText: 'Comandante / Arquétipo',
                            isDense: true,
                          ),
                          onChanged: (v) {
                            participants[i] = participants[i].copyWith(
                              commander: v.trim(),
                            );
                          },
                        ),
                      ),
                  ],
                  if (revision != null) ...[
                    const Divider(height: 24),
                    Text(
                      'Edição do Deck (${revision.deckName} · #${revision.deckHash})',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    if (diffWithCurrent != null && !diffWithCurrent.isEmpty) ...[
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.background,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Alterações desde esta partida:',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            const SizedBox(height: 4),
                            for (final a in diffWithCurrent.added)
                              Text(
                                a,
                                style: const TextStyle(
                                  color: Colors.greenAccent,
                                  fontSize: 12,
                                ),
                              ),
                            for (final r in diffWithCurrent.removed)
                              Text(
                                r,
                                style: const TextStyle(
                                  color: Colors.redAccent,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ] else if (diffWithCurrent != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Lista idêntica à versão atual do deck.',
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                        ),
                      ),
                    const SizedBox(height: 8),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: const Text('Ver lista desta edição'),
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.background,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            revision.cardsText.isEmpty
                                ? 'Sem cartas registradas.'
                                : revision.cardsText,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      TextButton.icon(
                        onPressed: () async {
                          await widget.store.deleteMatch(initial.id!);
                          mutated = true;
                          if (context.mounted) Navigator.pop(context);
                        },
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Excluir'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () async {
                          final updated = initial.copyWith(
                            winnerName: winner,
                            winType: winType,
                            notes: notes.text.trim(),
                            participants: [
                              for (final p in participants)
                                p.copyWith(isWinner: p.name == winner),
                            ],
                          );
                          await widget.store.saveMatch(updated);
                          mutated = true;
                          if (context.mounted) Navigator.pop(context);
                        },
                        child: const Text('Salvar alterações'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    notes.dispose();
    if (mounted) {
      await _load();
      if (mutated && mounted) {
        unawaited(_syncInBackground(force: true));
      }
    }
  }

  Future<void> _editMatchNotes(MatchRecord match) async {
    if (match.id == null) return;
    final savedNotes = await showDialog<String>(
      context: context,
      builder: (_) => _EditMatchNotesDialog(initialNotes: match.notes),
    );
    if (savedNotes == null || !mounted) return;
    await widget.store.updateMatchNotes(match.id!, savedNotes);
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    unawaited(_syncInBackground(force: true));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Anotações atualizadas!'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Widget _buildMatchCard(
    MatchRecord match,
    TextTheme text, {
    required bool inGrid,
  }) {
    final rev = match.revisionId == null ? null : _revisions[match.revisionId!];
    final mins = (match.durationSeconds / 60).round();
    return Card(
      margin: inGrid ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            onTap: () => _openMatchDetails(match),
            leading: const CircleAvatar(
              backgroundColor: AppTheme.background,
              child: Icon(Icons.emoji_events, color: AppTheme.accent),
            ),
            title: Text(
              match.winnerName.isEmpty
                  ? 'Empate / Sem vencedor'
                  : 'Vitória: ${match.winnerName}',
              maxLines: inGrid ? 2 : null,
              overflow: inGrid ? TextOverflow.ellipsis : null,
            ),
            subtitle: Text(
              [
                match.winType.label,
                '${match.playerCount} jogadores',
                if (mins > 0) '${mins}min',
                if (rev != null) '${rev.deckName} (#${rev.deckHash})',
              ].join(' · '),
              maxLines: inGrid ? 2 : null,
              overflow: inGrid ? TextOverflow.ellipsis : null,
            ),
            trailing: Text(
              match.playedAt.toLocal().toString().split(' ').first,
              style: text.labelSmall?.copyWith(color: AppTheme.muted),
            ),
          ),
          if (match.notes.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.notes_rounded,
                      size: 15,
                      color: AppTheme.muted,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      match.notes.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(color: AppTheme.muted),
                    ),
                  ),
                ],
              ),
            ),
          if (inGrid) const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: match.id == null
                    ? null
                    : () => _editMatchNotes(match),
                icon: const Icon(Icons.edit_note, size: 18),
                label: const Text('Editar minhas anotações'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Histórico de Partidas'),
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: ResponsivePageBody(
                maxWidth: 640,
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center),
                    TextButton(
                      onPressed: _load,
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              ),
            )
          : _matches.isEmpty
          ? Center(
              child: ResponsivePageBody(
                maxWidth: 640,
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.emoji_events_outlined,
                      size: 52,
                      color: AppTheme.muted,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Nenhuma partida salva ainda',
                      style: text.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Ao finalizar uma partida no Contador de Vida, você pode escolher salvá-la aqui vinculada à edição exata do seu deck.',
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(color: AppTheme.muted),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: SegmentedButton<int>(
                        key: const Key('match-history-mode-toggle'),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment<int>(
                            value: 0,
                            icon: Icon(Icons.list_alt_rounded, size: 18),
                            label: Text('Partidas'),
                          ),
                          ButtonSegment<int>(
                            value: 1,
                            icon: Icon(Icons.bar_chart_rounded, size: 18),
                            label: Text('Estatísticas'),
                          ),
                        ],
                        selected: <int>{_viewMode},
                        onSelectionChanged: (sel) {
                          if (sel.isEmpty) return;
                          setState(() => _viewMode = sel.single);
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: _viewMode == 1
                      ? _buildAnalyticsView(text)
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final isDesktop = constraints.maxWidth >= 860;
                            return CustomScrollView(
                              slivers: [
                                if (isDesktop)
                                  DesktopConstrainedSliver(
                                    maxWidth: 1100,
                                    minHorizontalPadding: 16,
                                    top: 12,
                                    bottom: 24,
                                    sliver: SliverGrid(
                                      gridDelegate:
                                          const SliverGridDelegateWithFixedCrossAxisCount(
                                            crossAxisCount: 2,
                                            mainAxisExtent: 204,
                                            crossAxisSpacing: 14,
                                            mainAxisSpacing: 14,
                                          ),
                                      delegate: SliverChildBuilderDelegate(
                                        (context, index) => _buildMatchCard(
                                          _matches[index],
                                          text,
                                          inGrid: true,
                                        ),
                                        childCount: _matches.length,
                                      ),
                                    ),
                                  )
                                else
                                  DesktopConstrainedSliver(
                                    maxWidth: 960,
                                    minHorizontalPadding: 16,
                                    top: 12,
                                    bottom: 24,
                                    sliver: SliverList.builder(
                                      itemCount: _matches.length,
                                      itemBuilder: (context, index) =>
                                          _buildMatchCard(
                                            _matches[index],
                                            text,
                                            inGrid: false,
                                          ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }

  static String _formatPct(int part, int total) {
    if (total <= 0) return '0%';
    final pct = part * 100 / total;
    return pct % 1 == 0
        ? '${pct.toStringAsFixed(0)}%'
        : '${pct.toStringAsFixed(1)}%';
  }

  Widget _buildAnalyticsView(TextTheme text) {
    final total = _matches.length;
    var myWins = 0;
    var durationSum = 0;
    var durationCount = 0;

    final deckStats = <String, _WinRateStat>{};
    final commanderStats = <String, _WinRateStat>{};
    final winTypeCounts = <WinType, int>{
      for (final wt in WinType.values) wt: 0,
    };

    for (final match in _matches) {
      winTypeCounts[match.winType] = (winTypeCounts[match.winType] ?? 0) + 1;
      if (match.durationSeconds > 0) {
        durationSum += match.durationSeconds;
        durationCount += 1;
      }
      if (match.winType != WinType.draw &&
          match.participants.any((p) => p.isSelf && p.isWinner)) {
        myWins += 1;
      }

      final revDeckName = match.revisionId == null
          ? ''
          : (_revisions[match.revisionId!]?.deckName.trim() ?? '');

      for (final p in match.participants) {
        final won = match.winType != WinType.draw && p.isWinner;
        var deckName = p.deckName.trim();
        if (deckName.isEmpty && p.isSelf && revDeckName.isNotEmpty) {
          deckName = revDeckName;
        }
        if (deckName.isNotEmpty) {
          final key = deckName.toLowerCase();
          final existing = deckStats[key];
          if (existing == null) {
            deckStats[key] = _WinRateStat(
              label: deckName,
              games: 1,
              wins: won ? 1 : 0,
            );
          } else {
            existing.games += 1;
            if (won) existing.wins += 1;
          }
        }

        final commander = p.commander.trim();
        if (commander.isNotEmpty) {
          final key = commander.toLowerCase();
          final existing = commanderStats[key];
          if (existing == null) {
            commanderStats[key] = _WinRateStat(
              label: commander,
              games: 1,
              wins: won ? 1 : 0,
            );
          } else {
            existing.games += 1;
            if (won) existing.wins += 1;
          }
        }
      }
    }

    int compareStats(_WinRateStat a, _WinRateStat b) {
      final byGames = b.games.compareTo(a.games);
      if (byGames != 0) return byGames;
      final byWins = b.wins.compareTo(a.wins);
      if (byWins != 0) return byWins;
      return a.label.toLowerCase().compareTo(b.label.toLowerCase());
    }

    final decks = deckStats.values.toList()..sort(compareStats);
    final commanders = commanderStats.values.toList()..sort(compareStats);
    final avgDurationLabel = durationCount == 0
        ? '—'
        : '${(durationSum / durationCount / 60).round()} min';

    return KeyedSubtree(
      key: const Key('match-history-analytics-view'),
      child: CustomScrollView(
        slivers: [
          DesktopConstrainedSliver(
            maxWidth: 960,
            minHorizontalPadding: 16,
            top: 12,
            bottom: 24,
            sliver: SliverList.list(
              children: [
                Text(
                  'Resumo Geral',
                  style: text.titleMedium?.copyWith(color: AppTheme.accent),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _AnalyticsStatCard(
                        label: 'Partidas',
                        value: '$total',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _AnalyticsStatCard(
                        label: 'Vitórias',
                        value: '$myWins',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _AnalyticsStatCard(
                        label: 'Winrate Geral',
                        value: _formatPct(myWins, total),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _AnalyticsStatCard(
                        label: 'Duração Média',
                        value: avgDurationLabel,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  'Winrate por Deck',
                  style: text.titleMedium?.copyWith(color: AppTheme.accent),
                ),
                const SizedBox(height: 8),
                if (decks.isEmpty)
                  _emptyAnalyticsCard(
                    'Nenhum deck vinculado nas partidas salvas ainda.',
                  )
                else
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          for (var i = 0; i < decks.length; i++) ...[
                            if (i > 0) const Divider(height: 16),
                            _WinRateBarRow(
                              title: decks[i].label,
                              summary:
                                  '${decks[i].wins} / ${decks[i].games} · ${_formatPct(decks[i].wins, decks[i].games)}',
                              ratio: decks[i].ratio,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                Text(
                  'Winrate por Comandante na Mesa',
                  style: text.titleMedium?.copyWith(color: AppTheme.accent),
                ),
                const SizedBox(height: 8),
                if (commanders.isEmpty)
                  _emptyAnalyticsCard(
                    'Nenhum comandante registrado nos participantes ainda.',
                  )
                else
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          for (var i = 0; i < commanders.length; i++) ...[
                            if (i > 0) const Divider(height: 16),
                            _WinRateBarRow(
                              title: commanders[i].label,
                              summary:
                                  '${commanders[i].wins} / ${commanders[i].games} · ${_formatPct(commanders[i].wins, commanders[i].games)}',
                              ratio: commanders[i].ratio,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                Text(
                  'Distribuição por Tipo de Vitória',
                  style: text.titleMedium?.copyWith(color: AppTheme.accent),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        for (var i = 0; i < WinType.values.length; i++) ...[
                          if (i > 0) const Divider(height: 16),
                          Builder(
                            builder: (_) {
                              final wt = WinType.values[i];
                              final count = winTypeCounts[wt] ?? 0;
                              return _WinRateBarRow(
                                title: wt.label,
                                summary:
                                    '$count · ${_formatPct(count, total)}',
                                ratio: total == 0 ? 0.0 : count / total,
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyAnalyticsCard(String message) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Text(message, style: const TextStyle(color: AppTheme.muted)),
    ),
  );
}

class _WinRateStat {
  _WinRateStat({required this.label, required this.games, required this.wins});

  final String label;
  int games;
  int wins;

  double get ratio => games <= 0 ? 0.0 : wins / games;
}

class _AnalyticsStatCard extends StatelessWidget {
  const _AnalyticsStatCard({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.labelSmall?.copyWith(color: AppTheme.muted),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: text.titleLarge?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WinRateBarRow extends StatelessWidget {
  const _WinRateBarRow({
    required this.title,
    required this.summary,
    required this.ratio,
  });

  final String title;
  final String summary;
  final double ratio;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              summary,
              style: const TextStyle(
                color: AppTheme.accent,
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: ratio.clamp(0.0, 1.0),
            minHeight: 6,
            backgroundColor: AppTheme.background,
          ),
        ),
      ],
    );
  }
}

class _EditMatchNotesDialog extends StatefulWidget {
  const _EditMatchNotesDialog({required this.initialNotes});

  final String initialNotes;

  @override
  State<_EditMatchNotesDialog> createState() => _EditMatchNotesDialogState();
}

class _EditMatchNotesDialogState extends State<_EditMatchNotesDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialNotes);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text('Minhas anotações'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(
          labelText: 'Anotações pessoais da partida',
          hintText: 'Jogadas marcantes, mulligans, aprendizados...',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text('Salvar'),
        ),
      ],
    );
  }
}
