import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../domain/match_record.dart';

class MatchHistoryScreen extends StatefulWidget {
  const MatchHistoryScreen({super.key, required this.store});
  final CollectionStore store;

  @override
  State<MatchHistoryScreen> createState() => _MatchHistoryScreenState();
}

class _MatchHistoryScreenState extends State<MatchHistoryScreen> {
  List<MatchRecord> _matches = [];
  Map<int, DeckRevision> _revisions = {};
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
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
      });
    } catch (error) {
      if (mounted) {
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
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Histórico de Partidas')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!),
                  TextButton(
                    onPressed: _load,
                    child: const Text('Tentar novamente'),
                  ),
                ],
              ),
            )
          : _matches.isEmpty
          ? Center(
              child: Padding(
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
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _matches.length,
              itemBuilder: (context, index) {
                final match = _matches[index];
                final rev = match.revisionId == null
                    ? null
                    : _revisions[match.revisionId!];
                final mins = (match.durationSeconds / 60).round();
                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    onTap: () => _openMatchDetails(match),
                    leading: const CircleAvatar(
                      backgroundColor: AppTheme.background,
                      child: Icon(
                        Icons.emoji_events,
                        color: AppTheme.accent,
                      ),
                    ),
                    title: Text(
                      match.winnerName.isEmpty
                          ? 'Empate / Sem vencedor'
                          : 'Vitória: ${match.winnerName}',
                    ),
                    subtitle: Text(
                      [
                        match.winType.label,
                        '${match.playerCount} jogadores',
                        if (mins > 0) '${mins}min',
                        if (rev != null) '${rev.deckName} (#${rev.deckHash})',
                      ].join(' · '),
                    ),
                    trailing: Text(
                      match.playedAt
                          .toLocal()
                          .toString()
                          .split(' ')
                          .first,
                      style: text.labelSmall?.copyWith(color: AppTheme.muted),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
