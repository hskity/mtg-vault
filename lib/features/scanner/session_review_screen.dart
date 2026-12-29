import 'scan_diagnostic_export.dart';
import 'dart:async';
import '../../data/scan_decision_journal.dart';
import '../../data/print_correction_memory.dart';
import '../../recognition/ocr_service.dart';
import 'print_details_screen.dart';
import 'print_choice_badge.dart';
import 'package:flutter/material.dart';
import '../../recognition/scan_telemetry.dart';
import '../../recognition/print_resolver.dart';
import '../../recognition/printed_name_index.dart';
import '../collection/collection_picker.dart';
import '../decks/deck_picker.dart';
import '../../data/official_images.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/card_print.dart';
import '../../domain/deck.dart';
import '../../domain/scan_draft.dart';
import '../../domain/collection_card.dart';
import '../cards/search_screen.dart';
import '../shared/card_widgets.dart';

class SessionReviewScreen extends StatefulWidget {
  const SessionReviewScreen({
    super.key,
    required this.store,
    required this.api,
    required this.drafts,
    this.editDraftId,
    this.targetDeckId,
    this.targetDeckName,
    this.targetDeckZone = DeckZone.mainboard,
  });
  final CollectionStore store;
  final ScryfallClient api;
  final List<ScanDraft> drafts;
  final String? editDraftId;
  final int? targetDeckId;
  final String? targetDeckName;
  final DeckZone targetDeckZone;
  @override
  State<SessionReviewScreen> createState() => _SessionReviewScreenState();
}

class _SessionReviewScreenState extends State<SessionReviewScreen> {
  late final List<ScanDraft> _drafts = List.of(widget.drafts);
  final _selected = <String>{};
  final Set<String> _savingDraftIds = {};
  bool _busy = false, _pickingDestination = false, _checking = false, _cancelChecks = false;
  String _checkStatus = "";
  bool _onlyPending = false;
  int _defaultGeneration = 0;
  void _setOnlyPending(bool value) => setState(() {
    _onlyPending = value;
    _selected.clear();
  });
  void _viewPending() => _setOnlyPending(true);
  void _pruneSelection() {
    if (_onlyPending)
      _selected.removeWhere((id) => _drafts.any((d) => d.id == id && d.ready));
  }

  @override
  void initState() {
    super.initState();
    ScanTelemetry.emit('review_open', {'draft_count': _drafts.length});
    if (widget.editDraftId != null)
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final drafts = _drafts.where((d) => d.id == widget.editDraftId);
        if (mounted && drafts.isNotEmpty) _choose(drafts.first);
      });
  }

  Future<void> _edit(ScanDraft draft, VoidCallback change) async {
    if (_savingDraftIds.contains(draft.id)) return;
    final before = draft.toRow();
    setState(() {
      _savingDraftIds.add(draft.id);
      change();
    });
    try {
      await widget.store.saveScanDraft(draft);
      ScanTelemetry.emit('review_persisted', {
        'draft_id': draft.id,
        'engine_ready': draft.ready,
        'print_id': draft.selected?.id,
        'inferred': draft.inferred,
        'needs_print_check': draft.needsPrintCheck,
        'finish': draft.finish.name,
        'allowed_finishes': draft.selected?.finishes,
        'pending_reasons': draft.pendingReasons.map((r) => r.name).toList(),
      });
    } catch (_) {
      final i = _drafts.indexOf(draft);
      if (i >= 0) _drafts[i] = ScanDraft.fromRow(before);
      if (mounted) showError(context, 'Não foi possível guardar a alteração.');
    } finally {
      _savingDraftIds.remove(draft.id);
      if (mounted) {
        setState(() {
          _pruneSelection();
        });
      }
    }
  }

  Future<void> _resolveNextPending() async {
    final nextPending = _drafts.where((d) => !d.ready).firstOrNull;
    if (nextPending == null) return;
    final reasons = nextPending.pendingReasons;
    if (reasons.contains(ScanPendingReason.unidentified) ||
        reasons.contains(ScanPendingReason.edition) ||
        reasons.contains(ScanPendingReason.inferred)) {
      await _choose(nextPending);
      return;
    }
    if (nextPending.selected != null && !nextPending.finishValid) {
      final validFinishes = [
        for (final finish in CardFinish.values)
          if (nextPending.selected!.finishes.contains(finish.name)) finish,
      ];
      if (validFinishes.length == 1) {
        final onlyFinish = validFinishes.single;
        await _edit(nextPending, () {
          nextPending.foil = onlyFinish != CardFinish.nonfoil;
          nextPending.etched = onlyFinish == CardFinish.etched;
        });
      } else if (validFinishes.isNotEmpty) {
        final chosen = await showModalBottomSheet<CardFinish>(
          context: context,
          showDragHandle: true,
          builder: (ctx) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(
                    'Acabamento de ${nextPending.selected!.displayName}',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                  subtitle: const Text(
                    'Escolha um acabamento disponível para esta edição',
                  ),
                ),
                for (final finish in validFinishes)
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: Text(finishLabel(finish)),
                    onTap: () => Navigator.pop(ctx, finish),
                  ),
              ],
            ),
          ),
        );
        if (chosen != null && mounted) {
          await _edit(nextPending, () {
            nextPending.foil = chosen != CardFinish.nonfoil;
            nextPending.etched = chosen == CardFinish.etched;
          });
        }
      } else {
        await _choose(nextPending);
      }
      return;
    }
    if (reasons.contains(ScanPendingReason.reprints) &&
        nextPending.selected != null) {
      await _verifyPrints(target: nextPending);
    }
  }

  Future<void> _choose(ScanDraft draft) async {
    ScanTelemetry.emit('review_choice_start', {'draft_id': draft.id});
    final card = await Navigator.push<CardPrint>(
      context,
      MaterialPageRoute(
        builder: (choiceContext) => Scaffold(
          appBar: AppBar(title: const Text('Escolher edição')),
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    if (draft.photo != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Image.memory(
                          draft.photo!,
                          height: 180,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.broken_image),
                        ),
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.search),
                      label: const Text('Pesquisar outra carta ou edição'),
                      onPressed: () async {
                        final found = await Navigator.push<CardPrint>(
                          choiceContext,
                          MaterialPageRoute(
                            builder: (_) => SearchScreen(
                              store: widget.store,
                              api: widget.api,
                              selectOnly: true,
                            ),
                          ),
                        );
                        if (choiceContext.mounted && found != null)
                          Navigator.pop(choiceContext, found);
                      },
                    ),
                    if (draft.photo != null &&
                        draft.candidates.length > 1 &&
                        draft.candidates
                                .map((c) => c.oracleId)
                                .toSet()
                                .length ==
                            1)
                      TextButton.icon(
                        icon: const Icon(Icons.compare),
                        label: const Text('Comparar símbolo e moldura'),
                        onPressed: () async {
                          final found = await Navigator.push<CardPrint>(
                            choiceContext,
                            MaterialPageRoute(
                              builder: (_) => PrintDetailsScreen(
                                photo: draft.photo!,
                                candidates: draft.candidates,
                                store: widget.store,
                              ),
                            ),
                          );
                          if (choiceContext.mounted && found != null)
                            Navigator.pop(choiceContext, found);
                        },
                      ),
                  ],
                ),
              ),
              SliverList.builder(
                itemCount: draft.candidates.length,
                itemBuilder: (_, index) {
                  final card = draft.candidates[index];
                  return PrintOption(
                    card: card,
                    onSelect: () => Navigator.pop(choiceContext, card),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    ScanTelemetry.emit('review_choice_return', {
      'draft_id': draft.id,
      'print_id': card?.id,
    });
    if (card != null && mounted)
      await _edit(draft, () {
        draft.selected = card;
        draft.printChoiceBasis = 'manual';
        if (!draft.candidates.any((c) => c.id == card.id))
          draft.candidates.add(card);
        draft.etched = false;
        draft.language = card.language;
        draft.languageSource = 'manual';
        draft.inferred = false;
        draft.needsPrintCheck = false;
      });
    // Only after persistence succeeds; a failed edit replaces the draft object.
    if (card != null &&
        _drafts.any(
          (d) =>
              identical(d, draft) &&
              d.selected?.id == card.id &&
              d.printChoiceBasis == 'manual',
        )) {
      if (draft.photo != null)
        unawaited(
          PrintCorrectionMemory(widget.store).remember(card, draft.photo!),
        );
      unawaited(
        ScanDecisionJournal(widget.store).append(
          session: 'review',
          attempt: 0,
          profile: 'manual',
          outcome: 'manual_choice_saved',
          draftId: draft.id,
          manualChoice: card,
          reading: OcrReading(card.name, const [], nameHint: card.name),
        ),
      );
    }
  }

  Future<void> _remove(ScanDraft draft) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Remover esta leitura?'),
        content: const Text('Ela não será adicionada à coleção.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.store.removeScanDraft(draft.id);
      ScanTelemetry.emit('review_removed', {'draft_id': draft.id});
      if (mounted)
        setState(() {
          _drafts.remove(draft);
          _selected.remove(draft.id);
        });
    } catch (_) {
      if (mounted) showError(context, 'Não foi possível remover.');
    } finally {
      if (mounted)
        setState(() {
          _pruneSelection();
          _busy = false;
        });
    }
  }

  Future<void> _batch() async {
    String? language;
    CardCondition? condition;
    CardFinish? finish;
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (_, update) => AlertDialog(
          title: Text('Editar ${_selected.length} leituras'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: language,
                  decoration: const InputDecoration(labelText: 'Idioma'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Manter idioma'),
                    ),
                    for (final code in [
                      'und',
                      'en',
                      'pt',
                      'es',
                      'fr',
                      'de',
                      'it',
                      'ja',
                      'ko',
                      'ru',
                      'zhs',
                      'zht',
                    ])
                      DropdownMenuItem(
                        value: code,
                        child: Text(languageLabel(code)),
                      ),
                  ],
                  onChanged: (v) => update(() => language = v),
                ),
                DropdownButtonFormField<CardCondition>(
                  initialValue: condition,
                  decoration: const InputDecoration(labelText: 'Condição'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Manter condição'),
                    ),
                    for (final v in CardCondition.values)
                      DropdownMenuItem(
                        value: v,
                        child: Text(conditionLabel(v)),
                      ),
                  ],
                  onChanged: (v) => update(() => condition = v),
                ),
                DropdownButtonFormField<CardFinish>(
                  initialValue: finish,
                  decoration: const InputDecoration(labelText: 'Acabamento'),
                  items: [
                    const DropdownMenuItem(
                      value: null,
                      child: Text('Manter acabamento'),
                    ),
                    for (final v in CardFinish.values)
                      DropdownMenuItem(value: v, child: Text(finishLabel(v))),
                  ],
                  onChanged: (v) => update(() => finish = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Aplicar'),
            ),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    final changes = _drafts
        .where((d) => _selected.contains(d.id))
        .map((d) => ScanDraft.fromRow(d.toRow()))
        .toList();
    if (finish != null &&
        changes.any(
          (d) =>
              d.selected == null ||
              !d.selected!.finishes.contains(finish!.name),
        )) {
      showError(
        context,
        'O acabamento não é compatível com todas as impressões selecionadas. Nada foi alterado.',
      );
      return;
    }
    if (language != null &&
        language != 'und' &&
        changes.any(
          (d) => d.selected != null && d.selected!.language != language,
        )) {
      showError(
        context,
        'O idioma não corresponde a todas as impressões selecionadas. Escolha a impressão nesse idioma antes de aplicar. Nada foi alterado.',
      );
      return;
    }
    for (final d in changes) {
      if (language != null) {
        d.language = language!;
        d.languageSource = 'manual';
      }
      if (condition != null) d.condition = condition!;
      if (finish != null) {
        d.foil = finish != CardFinish.nonfoil;
        d.etched = finish == CardFinish.etched;
      }
    }
    await _saveBatch(changes);
  }

  Future<void> _markSelectedFoil() async {
    if (_busy || _selected.isEmpty) return;
    final selected = _drafts.where((d) => _selected.contains(d.id)).toList();
    final incompatible = selected
        .where(
          (d) => d.selected == null || !d.selected!.finishes.contains('foil'),
        )
        .toList();
    if (incompatible.isNotEmpty) {
      final names = incompatible
          .map(
            (d) =>
                '${_drafts.indexOf(d) + 1}. ${d.selected?.displayName ?? d.recognizedName ?? 'Carta não identificada'}',
          )
          .join('\n');
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Confira o acabamento'),
          content: SingleChildScrollView(
            child: Text(
              'Estas leituras precisam de uma impressão que aceite foil:\n\n$names\n\nNada foi alterado. Escolha a edição ou retire essas cartas da seleção.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Entendi'),
            ),
          ],
        ),
      );
      return;
    }
    final changes = [
      for (final d in selected)
        ScanDraft.fromRow(d.toRow())
          ..foil = true
          ..etched = false,
    ];
    await _saveBatch(changes);
  }

  Future<void> _saveBatch(List<ScanDraft> changes) async {
    setState(() => _busy = true);
    try {
      await widget.store.saveScanDrafts(changes);
      if (mounted)
        setState(() {
          for (final d in changes) {
            final i = _drafts.indexWhere((old) => old.id == d.id);
            if (i >= 0) _drafts[i] = d;
          }
        });
    } catch (_) {
      if (mounted)
        showError(context, 'O lote não foi alterado. Tente novamente.');
    } finally {
      if (mounted)
        setState(() {
          _pruneSelection();
          _busy = false;
        });
    }
  }

  bool _canApplyDefault(ScanDraft d) =>
      d.printChoiceBasis != 'manual' &&
      (d.selected == null || d.inferred || d.needsPrintCheck);

  Future<void> _applyDefaults({ScanDraft? target}) async {
    if (_busy) return;
    final pending = _drafts
        .where(
          (d) => _canApplyDefault(d) && (target == null || d.id == target.id),
        )
        .toList();
    setState(() {
      _busy = _checking = true;
      _cancelChecks = false;
    });
    final generation = ++_defaultGeneration;
    final results = <String, Recognition>{};
    final updates = <ScanDraft>[];
    try {
      PrintedNameIndex? printedNames;
      try {
        printedNames = await PrintedNameIndex.load();
      } catch (_) {}
      for (var i = 0; i < pending.length; i++) {
        if (!mounted || _cancelChecks) return;
        final d = pending[i];
        final names = d.candidates.map((c) => c.name).toSet();
        final name =
            d.recognizedName ??
            d.selected?.name ??
            (names.length == 1 ? names.single : null);
        if (name == null || name.trim().isEmpty) continue;
        setState(
          () => _checkStatus =
              'Aplicando impressão básica ${i + 1}/${pending.length}…',
        );
        final timer = Stopwatch()..start();
        final result = results[name] ??=
            await PrintResolver(widget.api, printedNames: printedNames)
                .resolveDefaultName(
                  name,
                  stillCurrent: () =>
                      mounted &&
                      generation == _defaultGeneration &&
                      !_cancelChecks &&
                      timer.elapsed < const Duration(seconds: 15),
                )
                .timeout(const Duration(seconds: 15));
        if (!mounted || _cancelChecks) return;
        final chosen = result.suggestedPrint;
        if (chosen == null ||
            result.stale ||
            (!result.standardAssumed &&
                !result.uniquePrintVerified &&
                !result.exactEvidence))
          continue;
        final updated = ScanDraft.fromRow(d.toRow())
          ..selected = chosen
          ..inferred = false
          ..needsPrintCheck = false
          ..language = 'en'
          ..languageSource = 'default_en'
          ..printChoiceBasis = result.standardAssumed
              ? 'standard_assumed'
              : result.uniquePrintVerified
              ? 'unique_catalogue'
              : 'exact_footer';
        updated.candidates
          ..clear()
          ..addAll(result.candidates.map((c) => c.card));
        updates.add(updated);
      }
      if (!mounted || _cancelChecks) return;
      // Atomic persistence before replacing UI state. Photos/finish and manual choices stay intact.
      await widget.store.saveScanDrafts(updates);
      if (!mounted) return;
      setState(() {
        for (final d in updates) {
          final index = _drafts.indexWhere((old) => old.id == d.id);
          if (index >= 0) _drafts[index] = d;
          ScanTelemetry.emit('review_default_applied', {
            'draft_id': d.id,
            'print_id': d.selected?.id,
            'print_choice_basis': d.printChoiceBasis,
            'engine_ready': d.ready,
          });
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${updates.length} leituras atualizadas. Impressões básicas assumidas ficam identificadas; confira acabamentos pendentes.',
          ),
        ),
      );
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Não foi possível aplicar as impressões básicas. As leituras foram preservadas.',
        );
    } finally {
      _defaultGeneration++;
      if (mounted)
        setState(() {
          _pruneSelection();
          _busy = _checking = false;
          _checkStatus = '';
        });
    }
  }

  Future<void> _verifyPrints({ScanDraft? target}) async {
    if (_busy) return;
    final groups = <String, List<ScanDraft>>{};
    for (final d in _drafts.where(
      (d) =>
          d.needsPrintCheck &&
          d.selected != null &&
          (target == null || d.id == target.id),
    )) {
      (groups[d.selected!.id] ??= []).add(d);
    }
    setState(() {
      _busy = true;
      _checking = true;
      _cancelChecks = false;
    });
    var done = 0;
    try {
      for (final group in groups.values) {
        if (!mounted || _cancelChecks) return;
        setState(
          () => _checkStatus =
              'Verificando ${++done}/${groups.length} impressões…',
        );
        final card = group.first.selected!;
        final result = await widget.api.possibleReprints(card);
        if (!mounted || _cancelChecks) return;
        if (result.stale)
          throw StateError('Dados vencidos. Confira manualmente a impressão.');
        final alternatives = result.value
            .where((c) => c.id != card.id && c.oracleId == card.oracleId)
            .toList();
        final updated = group.map((d) => ScanDraft.fromRow(d.toRow())).toList();
        for (final d in updated) {
          for (final alternative in alternatives) {
            if (!d.candidates.any((c) => c.id == alternative.id))
              d.candidates.add(alternative);
          }
          d.needsPrintCheck = false;
          if (alternatives.isNotEmpty) {
            d.selected = null;
            d.inferred = true;
          }
        }
        await widget.store.saveScanDrafts(updated);
        if (!mounted) return;
        setState(() {
          for (final d in updated) {
            final i = _drafts.indexWhere((old) => old.id == d.id);
            if (i >= 0) _drafts[i] = d;
          }
        });
      }
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Verificação indisponível. As leituras estão guardadas; confira a impressão manualmente.',
        );
    } finally {
      if (mounted)
        setState(() {
          _pruneSelection();
          _busy = false;
          _checking = false;
          _checkStatus = "";
        });
    }
  }

  Future<void> _commitToDeckId(
    int deckId, {
    DeckZone zone = DeckZone.mainboard,
  }) async {
    final count = await widget.store.commitScanDraftsToDeck(
      deckId: deckId,
      zone: zone,
    );
    ScanTelemetry.emit('review_commit_done', {'count': count});
    OfficialImages.prefetch(_drafts.map((d) => d.selected?.thumbnailUri));
    if (mounted) Navigator.pop(context, count);
  }

  bool get _canCommit =>
      !_busy &&
      !_pickingDestination &&
      _savingDraftIds.isEmpty &&
      _drafts.isNotEmpty &&
      !_drafts.any((d) => !d.ready);

  Future<void> _runCommitFlow(Future<void> Function() action) async {
    if (!_canCommit) return;
    setState(() => _pickingDestination = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showError(
          context,
          'Não foi possível salvar o lote. As leituras continuam guardadas.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _pruneSelection();
          _pickingDestination = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _saveToDeck() => _runCommitFlow(() async {
    final deck = await chooseOrCreateDeck(
      context,
      widget.store,
      api: widget.api,
    );
    if (deck == null || deck.id == null || !mounted) return;
    setState(() => _busy = true);
    await _commitToDeckId(deck.id!);
  });

  Future<void> _saveToCollection() => _runCommitFlow(() async {
    final destination = await chooseCollection(context, widget.store);
    if (destination == null || !mounted) return;
    setState(() => _busy = true);
    final count = await widget.store.commitScanDrafts(
      collectionId: destination.id,
    );
    for (final draft in _drafts) {
      ScanTelemetry.emit('collection_committed', {
        'draft_id': draft.id,
        'print_id': draft.selected?.id,
        'collection_id': destination.id,
      });
    }
    ScanTelemetry.emit('review_commit_done', {'count': count});
    OfficialImages.prefetch(_drafts.map((d) => d.selected?.thumbnailUri));
    if (mounted) Navigator.pop(context, count);
  });

  Future<void> _save() => _runCommitFlow(() async {
    if (widget.targetDeckId == null) return;
    setState(() => _busy = true);
    await _commitToDeckId(
      widget.targetDeckId!,
      zone: widget.targetDeckZone,
    );
  });

  @override
  Widget build(BuildContext context) {
    final pending = _drafts.where((d) => !d.ready).length;
    final checks = _drafts.where((d) => d.needsPrintCheck).length;
    final visible = [
      for (var i = 0; i < _drafts.length; i++)
        if (!_onlyPending || !_drafts[i].ready) i,
    ];
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Revisar sessão'),
          actions: [
            IconButton(
              tooltip: 'Exportar diagnóstico',
              onPressed: _busy
                  ? null
                  : () => exportScanDiagnostics(context, widget.store),
              icon: const Icon(Icons.file_download_outlined),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Text(
                '${_drafts.length} leituras · $pending pendentes de revisão',
              ),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 2,
              children: [
                FilterChip(
                  label: const Text('Somente pendentes'),
                  selected: _onlyPending,
                  onSelected: _busy ? null : _setOnlyPending,
                ),
                if (visible.isNotEmpty)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            final ids = visible
                                .map((i) => _drafts[i].id)
                                .toSet();
                            if (_selected.containsAll(ids)) {
                              _selected.removeAll(ids);
                            } else {
                              _selected.addAll(ids);
                            }
                          }),
                    child: Text(
                      visible.every((i) => _selected.contains(_drafts[i].id))
                          ? 'Limpar seleção'
                          : 'Selecionar todas',
                    ),
                  ),
                if (pending > 0) ...[
                  TextButton(
                    onPressed: _busy ? null : _viewPending,
                    child: Text('Ver pendências ($pending)'),
                  ),
                  FilledButton.tonalIcon(
                    key: const Key('session-review-next-pending'),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _busy ? null : _resolveNextPending,
                    icon: const Icon(Icons.skip_next_rounded, size: 18),
                    label: const Text('Resolver próxima'),
                  ),
                ],
              ],
            ),
            if (_onlyPending && pending == 0)
              const Text('Todas as leituras estão prontas.'),
            if (checks > 0)
              TextButton(
                onPressed: _busy ? null : _verifyPrints,
                child: Text('Verificar reimpressões ($checks)'),
              ),
            if (_checking) ...[
              Text(_checkStatus),
              TextButton(
                onPressed: () => setState(() => _cancelChecks = true),
                child: const Text('Cancelar verificação'),
              ),
            ],
            if (_drafts.any(_canApplyDefault))
              TextButton.icon(
                onPressed: _busy ? null : _applyDefaults,
                icon: const Icon(Icons.auto_fix_high),
                label: const Text('Aplicar impressão básica às pendentes'),
              ),
            if (_selected.isNotEmpty) ...[
              TextButton.icon(
                onPressed: _busy ? null : _markSelectedFoil,
                icon: const Icon(Icons.auto_awesome),
                label: Text('Marcar ${_selected.length} como foil'),
              ),
              TextButton(
                onPressed: _busy ? null : _batch,
                child: Text('Editar ${_selected.length} selecionadas'),
              ),
            ],
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: ListView.builder(
                itemCount: visible.length,
                itemBuilder: (_, row) {
                  final i = visible[row];
                  final d = _drafts[i];
                  final card =
                      d.selected ??
                      (d.candidates.isEmpty ? null : d.candidates.first);
                  return Card(
                    key: ValueKey(d.id),
                    margin: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Checkbox(
                                value: _selected.contains(d.id),
                                onChanged: _busy
                                    ? null
                                    : (v) => setState(() {
                                        if (v == true)
                                          _selected.add(d.id);
                                        else
                                          _selected.remove(d.id);
                                      }),
                              ),
                              if (d.photo != null)
                                Image.memory(
                                  d.photo!,
                                  width: 56,
                                  errorBuilder: (_, __, ___) =>
                                      const Icon(Icons.broken_image),
                                ),
                              if (d.selected != null &&
                                  !d.inferred &&
                                  !d.needsPrintCheck) ...[
                                const SizedBox(width: 8),
                                CardPicture(
                                  d.selected!.thumbnailUri,
                                  width: 64,
                                ),
                              ],
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${i + 1}. ${d.selected?.displayName ?? d.recognizedName ?? (card == null ? 'Carta não identificada' : 'Possível carta: ${card.displayName}')}',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                    Text(
                                      d.selected == null
                                          ? 'Edição não identificada · ${d.candidates.length} sugestões'
                                          : '${card!.setName}\n${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                                    ),
                                    if (d.selected != null)
                                      PrintChoiceBadge(
                                        basis: d.printChoiceBasis,
                                        needsReview:
                                            d.inferred || d.needsPrintCheck,
                                      ),
                                    for (final reason in d.pendingReasons)
                                      Text(
                                        reason.label,
                                        style: TextStyle(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.error,
                                        ),
                                      ),
                                    if (d.selected != null && !d.finishValid)
                                      Text(
                                        'Acabamentos disponíveis: ${d.selected!.finishes.map((f) => f == 'nonfoil'
                                            ? 'Comum'
                                            : f == 'etched'
                                            ? 'Etched foil'
                                            : 'Foil').join(', ')}. Confira a carta física ou altere a edição.',
                                      ),
                                    Text(
                                      '${languageLabel(d.language)} · ${conditionLabel(d.condition)}',
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: _busy ? null : () => _choose(d),
                                child: Text(
                                  d.selected == null || d.inferred
                                      ? 'Escolher edição'
                                      : 'Alterar edição',
                                ),
                              ),
                              if (_canApplyDefault(d))
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _applyDefaults(target: d),
                                  child: const Text('Usar impressão básica'),
                                ),
                              if (d.needsPrintCheck && d.selected != null)
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _verifyPrints(target: d),
                                  child: const Text('Verificar esta impressão'),
                                ),
                              if (d.selected != null && !d.finishValid)
                                PopupMenuButton<CardFinish>(
                                  enabled:
                                      !_busy && !_savingDraftIds.contains(d.id),
                                  tooltip: 'Corrigir acabamento',
                                  itemBuilder: (_) => [
                                    for (final finish in CardFinish.values)
                                      if (d.selected!.finishes.contains(
                                        finish.name,
                                      ))
                                        PopupMenuItem(
                                          value: finish,
                                          child: Text(finishLabel(finish)),
                                        ),
                                  ],
                                  onSelected: (finish) => _edit(d, () {
                                    d.foil = finish != CardFinish.nonfoil;
                                    d.etched = finish == CardFinish.etched;
                                  }),
                                  child: const Padding(
                                    padding: EdgeInsets.all(12),
                                    child: Text('Corrigir acabamento'),
                                  ),
                                ),
                              IconButton(
                                tooltip: 'Remover leitura',
                                onPressed: _busy ? null : () => _remove(d),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                          if (card != null)
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Foil'),
                              value: d.foil,
                              onChanged:
                                  _busy ||
                                      _savingDraftIds.contains(d.id) ||
                                      d.selected == null
                                  ? null
                                  : (v) => _edit(d, () {
                                      d.foil = v!;
                                      d.etched =
                                          d.foil &&
                                          !card.finishes.contains('foil') &&
                                          card.finishes.contains('etched');
                                    }),
                            ),
                          if (d.foil &&
                              card != null &&
                              card.finishes.contains('etched'))
                            CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Etched foil'),
                              value: d.etched,
                              onChanged:
                                  _busy ||
                                      _savingDraftIds.contains(d.id) ||
                                      !card.finishes.contains('foil')
                                  ? null
                                  : (v) => _edit(d, () => d.etched = v!),
                            ),
                          if (d.selected != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: SegmentedButton<CardFinish>(
                                key: ValueKey('review-finish-toggle-${d.id}'),
                                style: SegmentedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                showSelectedIcon: false,
                                emptySelectionAllowed: true,
                                segments: [
                                  ButtonSegment(
                                    value: CardFinish.nonfoil,
                                    label: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Normal'),
                                    ),
                                    enabled: d.selected!.finishes.contains(
                                      'nonfoil',
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: CardFinish.foil,
                                    label: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Foil'),
                                    ),
                                    enabled: d.selected!.finishes.contains(
                                      'foil',
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: CardFinish.etched,
                                    label: const FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text('Etched'),
                                    ),
                                    enabled: d.selected!.finishes.contains(
                                      'etched',
                                    ),
                                  ),
                                ],
                                selected: d.finishValid
                                    ? <CardFinish>{d.finish}
                                    : const <CardFinish>{},
                                onSelectionChanged:
                                    _busy || _savingDraftIds.contains(d.id)
                                    ? null
                                    : (values) {
                                        if (values.isEmpty) return;
                                        final chosen = values.single;
                                        if (!d.selected!.finishes.contains(
                                          chosen.name,
                                        )) {
                                          return;
                                        }
                                        _edit(d, () {
                                          d.foil = chosen != CardFinish.nonfoil;
                                          d.etched =
                                              chosen == CardFinish.etched;
                                        });
                                      },
                              ),
                            ),
                          if (d.selected != null && !d.finishValid)
                            const Text(
                              'Acabamento indisponível nesta edição. Confira Foil ou altere a edição.',
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (pending > 0)
                      Text(
                        '$pending cartas impedem salvar. Use Ver pendências para corrigir cada motivo.',
                      ),
                    if (widget.targetDeckId == null)
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              onPressed: _canCommit ? _saveToDeck : null,
                              icon: const Icon(Icons.style_outlined, size: 18),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Salvar em Deck'),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                              ),
                              onPressed: _canCommit ? _saveToCollection : null,
                              icon: const Icon(
                                Icons.collections_bookmark_outlined,
                                size: 18,
                              ),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _busy ? 'Salvando…' : 'Salvar na Coleção',
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _canCommit ? _save : null,
                          child: Text(
                            _busy
                                ? 'Salvando…'
                                : 'Confirmar e adicionar ${_drafts.length} cartas',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
