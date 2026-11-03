import 'package:flutter/material.dart';

import 'dart:io';

import '../../core/app_theme.dart';
import '../../domain/collection_card.dart';
import '../../domain/card_print.dart';
import '../../data/official_images.dart';

String finishLabel(CardFinish finish) => switch (finish) {
  CardFinish.nonfoil => 'Non-Foil',
  CardFinish.foil => 'Foil',
  CardFinish.etched => 'Etched Foil',
};
String conditionLabel(CardCondition condition) =>
    condition == CardCondition.unspecified
    ? 'Não informada'
    : condition.name.toUpperCase();
String languageLabel(String code) =>
    const {
      'und': 'Não identificado',
      'en': 'Inglês',
      'pt': 'Português',
      'es': 'Espanhol',
      'fr': 'Francês',
      'de': 'Alemão',
      'it': 'Italiano',
      'ja': 'Japonês',
      'ko': 'Coreano',
      'ru': 'Russo',
      'zhs': 'Chinês simplificado',
      'zht': 'Chinês tradicional',
    }[code] ??
    code.toUpperCase();

class CardPicture extends StatefulWidget {
  const CardPicture(this.uri, {super.key, this.width = 64});
  final String? uri;
  final double width;
  @override
  State<CardPicture> createState() => _CardPictureState();
}

class _CardPictureState extends State<CardPicture> {
  Future<File?>? _file;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CardPicture oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) _load();
  }

  void _load() {
    _file = widget.uri == null
        ? null
        : OfficialImages.load(
            widget.width <= 180
                ? OfficialImages.thumbnail(widget.uri!)
                : widget.uri!,
          );
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.width,
    child: AspectRatio(
      aspectRatio: 63 / 88,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: FutureBuilder<File?>(
          future: _file,
          builder: (_, snapshot) =>
              snapshot.connectionState == ConnectionState.waiting
              ? const ColoredBox(
                  color: AppTheme.surface,
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : snapshot.data == null
              ? _placeholder()
              : Image.file(
                  snapshot.data!,
                  fit: BoxFit.contain,
                  cacheWidth:
                      (widget.width * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                  errorBuilder: (_, __, ___) => _placeholder(),
                ),
        ),
      ),
    ),
  );
  Widget _placeholder() => const ColoredBox(
    color: AppTheme.surface,
    child: Center(child: Icon(Icons.style_outlined)),
  );
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(error.toString())));
}

class PrintOption extends StatelessWidget {
  const PrintOption({
    super.key,
    required this.card,
    required this.onSelect,
    this.note,
  });
  final CardPrint card;
  final VoidCallback onSelect;
  final String? note;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            label: 'Ampliar imagem de ${card.displayName}',
            child: InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (dialogContext) => Dialog(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${card.displayName}\n${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          CardPicture(
                            card.imageUri ?? card.thumbnailUri,
                            width: 280,
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Fechar'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              child: Column(
                children: [
                  CardPicture(card.thumbnailUri, width: 100),
                  const SizedBox(height: 4),
                  const Row(
                    children: [Icon(Icons.zoom_in, size: 16), Text('Ampliar')],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  card.displayName,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(card.setName),
                Text(
                  '${card.setCode.toUpperCase()} · #${card.collectorNumber}',
                ),
                Text(languageLabel(card.language)),
                if (card.variants.isNotEmpty) Text(card.variants.join(', ')),
                if (note != null) Text(note!),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: onSelect,
                  child: const Text('Selecionar'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
