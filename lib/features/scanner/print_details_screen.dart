import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../data/collection_store.dart';
import '../../data/official_images.dart';
import '../../data/print_correction_memory.dart';
import '../../domain/card_print.dart';
import '../../recognition/print_details.dart';
import '../shared/card_widgets.dart';

class PrintDetailsScreen extends StatefulWidget {
  const PrintDetailsScreen({
    super.key,
    required this.photo,
    required this.candidates,
    required this.store,
  });
  final Uint8List photo;
  final List<CardPrint> candidates;
  final CollectionStore store;
  @override
  State<PrintDetailsScreen> createState() => _PrintDetailsScreenState();
}

class _PrintDetailsScreenState extends State<PrintDetailsScreen> {
  bool _loading = true;
  List<Map<String, Object>> _ranked = [];
  Set<String> _hints = {};
  String? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_compare());
  }

  Future<void> _compare() async {
    final references = <Map<String, Object>>[];
    try {
      final oracles = widget.candidates.map((c) => c.oracleId).toSet();
      if (oracles.length != 1 || oracles.single.isEmpty) {
        _error = 'Confirme primeiro o nome da carta.';
        return;
      }
      _hints = await PrintCorrectionMemory(
        widget.store,
      ).hints(oracles.single, widget.photo, widget.candidates);
      final clock = Stopwatch()..start();
      // At most eight images, two at a time, only on this explicit review route.
      // Cache has bounded queues/timeouts; no camera or auto-capture work here.
      final cards = widget.candidates.take(8).toList();
      for (
        var i = 0;
        i < cards.length && mounted && clock.elapsedMilliseconds < 6000;
        i += 2
      ) {
        final batch = await Future.wait(
          cards.skip(i).take(2).map((card) async {
            final url = card.imageUri;
            if (url == null) return null;
            try {
              final file = await OfficialImages.load(
                url,
              ).timeout(const Duration(seconds: 2));
              if (file == null) return null;
              return <String, Object>{
                'id': card.id,
                'bytes': await file.readAsBytes(),
              };
            } catch (_) {
              return null;
            }
          }),
        );
        references.addAll(batch.whereType<Map<String, Object>>());
      }
      if (!mounted) return;
      _ranked = references.isEmpty
          ? []
          : await compute(rankPrintDetails, {
              'photo': widget.photo,
              'references': references,
            });
      if (_ranked.isEmpty)
        _error = 'Sem referências disponíveis. Escolha pela edição e número.';
    } catch (_) {
      _error = 'Comparação indisponível. A escolha manual continua disponível.';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final byId = {for (final c in widget.candidates) c.id: c};
    final rankedIds = _ranked.map((r) => r['id'] as String).toSet();
    final ordered = [
      for (final r in _ranked) byId[r['id']]!,
      ...widget.candidates.where((c) => !rankedIds.contains(c.id)),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Conferir símbolo e moldura')),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.all(12),
            sliver: SliverMainAxisGroup(
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    children: [
                      Image.memory(
                        widget.photo,
                        height: 210,
                        errorBuilder: (_, __, ___) =>
                            const Icon(Icons.broken_image),
                      ),
                      const Text(
                        'Compare símbolo, moldura e número do rodapé. A ordem visual é uma sugestão; toque em Selecionar para confirmar a edição.',
                      ),
                      if (_loading) const LinearProgressIndicator(),
                      if (_error != null) Text(_error!),
                      if (!_loading)
                        Text(
                          '${_ranked.length} de ${widget.candidates.length} impressões comparadas. Referências em inglês; enquadramento, idioma e reflexos podem alterar a ordem.',
                        ),
                    ],
                  ),
                ),
                SliverList.builder(
                  itemCount: ordered.length,
                  itemBuilder: (_, index) {
                    final c = ordered[index];
                    return Column(
                      children: [
                        if (_hints.contains(c.id))
                          const Text(
                            'Parecida com uma impressão que você corrigiu · confira',
                          ),
                        if (rankedIds.contains(c.id))
                          const Text('Sugestão visual · não confirma a edição'),
                        PrintOption(
                          card: c,
                          onSelect: () => Navigator.pop(context, c),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
