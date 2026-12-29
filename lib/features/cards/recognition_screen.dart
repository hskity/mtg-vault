import 'package:flutter/material.dart';

import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/collection_card.dart';
import '../../recognition/foil_detector.dart';
import '../../recognition/print_resolver.dart';
import '../shared/card_widgets.dart';
import 'confirmation_screen.dart';
import 'search_screen.dart';

class RecognitionScreen extends StatelessWidget {
  const RecognitionScreen({
    super.key,
    required this.recognition,
    required this.store,
    required this.api,
    this.initialFinish,
    this.footerIndicatesFoil,
    this.opticalSpecularityScore,
    this.onAdded,
  });
  final Recognition recognition;
  final CollectionStore store;
  final ScryfallClient api;
  final CardFinish? initialFinish;
  final bool? footerIndicatesFoil;
  final double? opticalSpecularityScore;
  final ValueChanged<int>? onAdded;

  Future<void> _select(BuildContext context, PrintCandidate candidate) async {
    final foilRes = resolveCardFinish(
      availableFinishes: candidate.card.finishes,
      footerIndicatesFoil: footerIndicatesFoil,
      opticalSpecularityScore: opticalSpecularityScore,
    );
    final chosenFinish =
        initialFinish != null &&
                footerIndicatesFoil == null &&
                opticalSpecularityScore == null &&
                candidate.card.finishes.contains(initialFinish!.name)
            ? initialFinish
            : foilRes.finish;
    final notes = [
      candidate.reason,
      foilRes.reason,
      if ((recognition.warning ?? '').isNotEmpty) recognition.warning!,
    ].join('\n');
    final saved = await Navigator.push<CollectionCard>(
      context,
      MaterialPageRoute(
        builder: (_) => ConfirmationScreen(
          card: candidate.card,
          store: store,
          stale: recognition.stale,
          confidence: candidate.confidence,
          initialFinish: chosenFinish,
          onAdded: onAdded,
          recognitionNote: notes,
          incorrectBuilder: (_) =>
              SearchScreen(store: store, api: api, onAdded: onAdded),
        ),
      ),
    );
    if (context.mounted && saved != null) Navigator.pop(context, saved);
  }

  Future<void> _manual(BuildContext context) async {
    final saved = await Navigator.push<CollectionCard>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(store: store, api: api, onAdded: onAdded),
      ),
    );
    if (context.mounted && saved != null) Navigator.pop(context, saved);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escolher impressão')),
    body: CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  recognition.warning ??
                      'Encontramos mais de uma possibilidade.',
                ),
                const SizedBox(height: 8),
                const Text(
                  'Confira edição, número, idioma e variante. A confiança é uma estimativa interna.',
                ),
                if (recognition.stale)
                  const Text('Resultados de cache vencido.'),
                TextButton(
                  onPressed: () => _manual(context),
                  child: const Text('Pesquisar manualmente'),
                ),
              ],
            ),
          ),
        ),
        SliverList.builder(
          itemCount: recognition.candidates.length,
          itemBuilder: (_, index) {
            final candidate = recognition.candidates[index];
            return PrintOption(
              card: candidate.card,
              onSelect: () => _select(context, candidate),
              note:
                  'Confiança estimada: ${(candidate.confidence * 100).round()}%',
            );
          },
        ),
      ],
    ),
  );
}
