import 'package:flutter/material.dart';

import '../../domain/deck_categorizer.dart';
import '../../domain/multi_card_photo_service.dart';
import '../../recognition/printed_name_index.dart';

/// Lista compartilhada de revisão de múltiplas cartas detectadas em foto de mesa.
class MultiCardReviewList extends StatefulWidget {
  const MultiCardReviewList({
    super.key,
    required this.initialCandidates,
    required this.onConfirm,
    this.engine,
    this.detectedRegions = 0,
    this.usedOfflineFallback = false,
    this.fallbackReason,
    this.printedNames,
    this.headerPreview,
  });

  final List<MultiCardScanCandidate> initialCandidates;
  final ValueChanged<List<ParsedDeckEntry>> onConfirm;
  final String? engine;
  final int detectedRegions;
  final bool usedOfflineFallback;
  final String? fallbackReason;
  final PrintedNameIndex? printedNames;
  final Widget? headerPreview;

  @override
  State<MultiCardReviewList> createState() => _MultiCardReviewListState();
}

class _MultiCardReviewListState extends State<MultiCardReviewList> {
  static const _bg = Color(0xFF0E1318);
  static const _surface = Color(0xFF151C24);
  static const _gold = Color(0xFFD4AF37);

  late List<MultiCardScanCandidate> _items;
  int _manualSeq = 0;

  @override
  void initState() {
    super.initState();
    _items = List<MultiCardScanCandidate>.of(widget.initialCandidates);
  }

  @override
  void didUpdateWidget(covariant MultiCardReviewList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.initialCandidates, widget.initialCandidates)) {
      _items = List<MultiCardScanCandidate>.of(widget.initialCandidates);
    }
  }

  bool get _allSelected =>
      _items.isNotEmpty && _items.every((item) => item.selected);

  int get _selectedCardTotal => _items
      .where((c) => c.selected && c.quantity > 0 && c.name.trim().isNotEmpty)
      .fold<int>(0, (sum, c) => sum + c.quantity);

  void _toggleSelectAll() {
    final nextSelected = !_allSelected;
    setState(() {
      _items = [
        for (final item in _items) item.copyWith(selected: nextSelected),
      ];
    });
  }

  void _toggleItem(int index, bool? selected) {
    final next = selected ?? false;
    setState(() {
      _items[index] = _items[index].copyWith(selected: next);
    });
  }

  void _changeQuantity(int index, int delta) {
    final current = _items[index];
    final nextQty = current.quantity + delta;
    if (nextQty < 1) return;
    setState(() {
      _items[index] = current.copyWith(quantity: nextQty, selected: true);
    });
  }

  Future<void> _editItem(int index) async {
    final item = _items[index];
    final form = await showDialog<_CandidateFormResult>(
      context: context,
      builder: (_) => _CandidateDialog(
        title: 'Editar carta',
        confirmLabel: 'Salvar',
        surfaceColor: _surface,
        initialName: item.name,
        initialSet: item.setCode?.toUpperCase() ?? '',
        initialNumber: item.collectorNumber ?? '',
        showNumber: true,
      ),
    );
    if (form == null || form.name.isEmpty || !mounted) return;

    final matched = MultiCardPhotoService.matchCanonicalName(
      form.name,
      widget.printedNames,
    );
    final rawSet = form.setCode.toLowerCase();
    final rawNum = form.collectorNumber;
    setState(() {
      _items[index] = item.copyWith(
        name: matched ?? form.name,
        setCode: rawSet.isEmpty ? null : rawSet,
        clearSetCode: rawSet.isEmpty,
        collectorNumber: rawNum.isEmpty ? null : rawNum,
        clearCollectorNumber: rawNum.isEmpty,
        matchedCanonicalName: matched,
        clearMatchedCanonicalName: matched == null,
        selected: true,
      );
    });
  }

  Future<void> _addManualCard() async {
    final form = await showDialog<_CandidateFormResult>(
      context: context,
      builder: (_) => const _CandidateDialog(
        title: 'Adicionar carta',
        confirmLabel: 'Adicionar',
        surfaceColor: _surface,
        showQuantity: true,
      ),
    );
    if (form == null || form.name.isEmpty || !mounted) return;

    final matched = MultiCardPhotoService.matchCanonicalName(
      form.name,
      widget.printedNames,
    );
    final rawSet = form.setCode.toLowerCase();
    final candidate = MultiCardScanCandidate(
      id: 'manual_${_manualSeq++}',
      name: matched ?? form.name,
      rawText: form.name,
      setCode: rawSet.isEmpty ? null : rawSet,
      quantity: form.quantity < 1 ? 1 : form.quantity,
      confidence: 1.0,
      selected: true,
      matchedCanonicalName: matched,
    );

    setState(() {
      _items = [..._items, candidate];
    });
  }

  void _confirm() {
    final entries = MultiCardPhotoService.candidatesToEntries(_items);
    if (entries.isEmpty) return;
    widget.onConfirm(entries);
  }

  String _summaryBadgeText() {
    final count = _items.length;
    final noun = count == 1 ? 'carta detectada' : 'cartas detectadas';
    if (widget.usedOfflineFallback) {
      return 'OCR offline no aparelho · $count ${count == 1 ? 'carta' : 'cartas'}';
    }
    if (widget.engine == 'tesseract_fallback') {
      return 'Fallback de texto · $count $noun';
    }
    if (widget.engine == 'manual_text') {
      return 'Lista analisada · $count ${count == 1 ? 'carta' : 'cartas'}';
    }
    return '$count $noun';
  }

  Color _confidenceColor(double conf) {
    if (conf >= 0.80) return const Color(0xFF4ADE80);
    if (conf >= 0.60) return _gold;
    return const Color(0xFFF59E0B);
  }

  @override
  Widget build(BuildContext context) {
    final totalSelected = _selectedCardTotal;
    final ctaLabel = totalSelected == 1
        ? 'Importar 1 carta'
        : 'Importar $totalSelected cartas';

    return Container(
      color: _bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.headerPreview != null) ...[
                  widget.headerPreview!,
                  const SizedBox(height: 10),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: _surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _gold.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Icon(
                            widget.usedOfflineFallback
                                ? Icons.offline_bolt_outlined
                                : Icons.auto_awesome,
                            size: 18,
                            color: _gold,
                          ),
                          Text(
                            _summaryBadgeText(),
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFF8F3E8),
                            ),
                          ),
                          if (widget.detectedRegions > 0 &&
                              !widget.usedOfflineFallback)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _gold.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                '${widget.detectedRegions} regiões',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: _gold,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                        ],
                      ),
                      if (widget.usedOfflineFallback &&
                          widget.fallbackReason != null &&
                          widget.fallbackReason!.trim().isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Servidor indisponível; texto extraído localmente.',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.7),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _items.isEmpty ? null : _toggleSelectAll,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _gold,
                              side: BorderSide(
                                color: _gold.withValues(alpha: 0.45),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: Icon(
                              _allSelected
                                  ? Icons.deselect
                                  : Icons.select_all,
                              size: 16,
                            ),
                            label: Text(
                              _allSelected ? 'Desmarcar' : 'Selecionar todas',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _addManualCard,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFF8F3E8),
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.24),
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('+ Adicionar carta'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: _items.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.style_outlined,
                            size: 44,
                            color: _gold.withValues(alpha: 0.7),
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Nenhuma carta detectada na lista.',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Use "+ Adicionar carta" ou tente outra foto.',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 12),
                    itemCount: _items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final item = _items[index];
                      final setUpper = item.setCode?.trim().toUpperCase() ?? '';
                      final colNum = item.collectorNumber?.trim() ?? '';
                      final printBadge = switch ((
                        setUpper.isNotEmpty,
                        colNum.isNotEmpty,
                      )) {
                        (true, true) => '$setUpper #$colNum',
                        (true, false) => setUpper,
                        (false, true) => '#$colNum',
                        (false, false) => '',
                      };
                      final confPct = '${(item.confidence * 100).round()}%';

                      return Container(
                        decoration: BoxDecoration(
                          color: _surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: item.selected
                                ? _gold.withValues(alpha: 0.45)
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: item.selected,
                              activeColor: _gold,
                              checkColor: _bg,
                              onChanged: (v) => _toggleItem(index, v),
                            ),
                            Expanded(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => _editItem(index),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                    horizontal: 4,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(
                                            child: Text(
                                              item.name,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 15,
                                                color: item.selected
                                                    ? const Color(0xFFF8F3E8)
                                                    : Colors.white54,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.edit_outlined,
                                            size: 14,
                                            color: Colors.white.withValues(
                                              alpha: 0.45,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        children: [
                                          if (printBadge.isNotEmpty)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: _gold.withValues(
                                                  alpha: 0.16,
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                printBadge,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: _gold,
                                                ),
                                              ),
                                            ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: _confidenceColor(
                                                item.confidence,
                                              ).withValues(alpha: 0.14),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              confPct,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: _confidenceColor(
                                                  item.confidence,
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (item.isMatched)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(
                                                  0xFF4ADE80,
                                                ).withValues(alpha: 0.14),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'Catálogo',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: Color(0xFF4ADE80),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Diminuir quantidade',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: item.quantity > 1
                                      ? () => _changeQuantity(index, -1)
                                      : null,
                                  icon: const Icon(Icons.remove, size: 18),
                                ),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    minWidth: 22,
                                  ),
                                  child: Text(
                                    '${item.quantity}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 15,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Aumentar quantidade',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _changeQuantity(index, 1),
                                  icon: const Icon(Icons.add, size: 18),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(
                color: _surface,
                border: Border(
                  top: BorderSide(color: _gold.withValues(alpha: 0.25)),
                ),
              ),
              child: FilledButton.icon(
                onPressed: totalSelected == 0 ? null : _confirm,
                style: FilledButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: _bg,
                  minimumSize: const Size.fromHeight(48),
                ),
                icon: const Icon(Icons.check),
                label: Text(
                  ctaLabel,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CandidateFormResult {
  const _CandidateFormResult({
    required this.name,
    required this.setCode,
    required this.collectorNumber,
    required this.quantity,
  });

  final String name;
  final String setCode;
  final String collectorNumber;
  final int quantity;
}

class _CandidateDialog extends StatefulWidget {
  const _CandidateDialog({
    required this.title,
    required this.confirmLabel,
    required this.surfaceColor,
    this.initialName = '',
    this.initialSet = '',
    this.initialNumber = '',
    this.showNumber = false,
    this.showQuantity = false,
  });

  final String title;
  final String confirmLabel;
  final Color surfaceColor;
  final String initialName;
  final String initialSet;
  final String initialNumber;
  final bool showNumber;
  final bool showQuantity;

  @override
  State<_CandidateDialog> createState() => _CandidateDialogState();
}

class _CandidateDialogState extends State<_CandidateDialog> {
  late final TextEditingController _nameCtrl = TextEditingController(
    text: widget.initialName,
  );
  late final TextEditingController _setCtrl = TextEditingController(
    text: widget.initialSet,
  );
  late final TextEditingController _numCtrl = TextEditingController(
    text: widget.initialNumber,
  );
  late final TextEditingController _qtyCtrl = TextEditingController(text: '1');

  @override
  void dispose() {
    _nameCtrl.dispose();
    _setCtrl.dispose();
    _numCtrl.dispose();
    _qtyCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    final qty = int.tryParse(_qtyCtrl.text.trim()) ?? 1;
    Navigator.pop(
      context,
      _CandidateFormResult(
        name: name,
        setCode: _setCtrl.text.trim(),
        collectorNumber: _numCtrl.text.trim(),
        quantity: qty < 1 ? 1 : qty,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: widget.surfaceColor,
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Nome da carta',
                hintText: 'Ex: Sol Ring',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (widget.showQuantity) ...[
                  SizedBox(
                    width: 88,
                    child: TextField(
                      controller: _qtyCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Qtd',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: TextField(
                    controller: _setCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: widget.showNumber
                          ? 'Edição (ex: CMM)'
                          : 'Edição (opcional)',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                if (widget.showNumber) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _numCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Número (ex: 410)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}
