import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../domain/collection_card.dart';
import '../../domain/card_print.dart';
import '../../domain/price_service.dart';
import 'card_picture_io.dart'
    if (dart.library.js_interop) 'card_picture_web.dart';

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

class CardPicture extends StatelessWidget {
  const CardPicture(this.uri, {super.key, this.width = 64});
  final String? uri;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: AspectRatio(
      aspectRatio: 63 / 88,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: PlatformCardPicture(uri: uri, width: width),
      ),
    ),
  );
}

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(error.toString())));
}

/// Extrai a URI da face traseira (`card_faces[1].image_uris`) de um JSON Scryfall.
String? extractBackImageUri(String? cardJson) {
  if (cardJson == null || cardJson.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(cardJson);
    if (decoded is Map<String, dynamic>) {
      return extractBackImageUriFromData(decoded);
    }
    if (decoded is Map) {
      return extractBackImageUriFromData(Map<String, dynamic>.from(decoded));
    }
  } catch (_) {}
  return null;
}

/// Extrai a URI da face traseira (`card_faces[1].image_uris`) a partir de um mapa Scryfall já decodificado.
String? extractBackImageUriFromData(Map<String, dynamic>? data) {
  if (data == null) return null;
  final faces = data['card_faces'];
  if (faces is! List || faces.length < 2) return null;
  final backFace = faces[1];
  if (backFace is! Map) return null;
  final images = backFace['image_uris'];
  if (images is! Map) return null;
  for (final key in const ['normal', 'large', 'small']) {
    final uri = images[key];
    if (uri is String && uri.trim().isNotEmpty) {
      return uri.trim();
    }
  }
  return null;
}

/// Retorna o preço USD disponível para um [CardPrint], priorizando o acabamento disponível.
double? cardPrintUsdPrice(CardPrint card) {
  if (card.finishes.contains('nonfoil') || card.finishes.isEmpty) {
    final nonfoil = card.priceUsd(CardFinish.nonfoil);
    if (nonfoil != null) return nonfoil;
  }
  if (card.finishes.contains('foil') || card.finishes.isEmpty) {
    final foil = card.priceUsd(CardFinish.foil);
    if (foil != null) return foil;
  }
  if (card.finishes.contains('etched') || card.finishes.isEmpty) {
    final etched = card.priceUsd(CardFinish.etched);
    if (etched != null) return etched;
  }
  return card.priceUsd(CardFinish.nonfoil) ??
      card.priceUsd(CardFinish.foil) ??
      card.priceUsd(CardFinish.etched);
}

/// Abre um lightbox escuro com zoom interativo (`1x..4x`) e botão para virar DFCs.
Future<void> showCardZoomDialog(
  BuildContext context, {
  required String name,
  String? imageUri,
  String? backImageUri,
  String? subtitle,
  String? priceLabel,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.78),
    builder: (dialogContext) => _CardZoomDialog(
      name: name,
      imageUri: imageUri,
      backImageUri: backImageUri,
      subtitle: subtitle,
      priceLabel: priceLabel,
    ),
  );
}

class _CardZoomDialog extends StatefulWidget {
  const _CardZoomDialog({
    required this.name,
    this.imageUri,
    this.backImageUri,
    this.subtitle,
    this.priceLabel,
  });

  final String name;
  final String? imageUri;
  final String? backImageUri;
  final String? subtitle;
  final String? priceLabel;

  @override
  State<_CardZoomDialog> createState() => _CardZoomDialogState();
}

class _CardZoomDialogState extends State<_CardZoomDialog> {
  bool _showingBack = false;

  bool get _hasBack =>
      widget.backImageUri != null && widget.backImageUri!.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screen = MediaQuery.sizeOf(context);
    final maxInnerWidth = math.max(160.0, screen.width - 64);
    final maxCardWidthByHeight = math.max(
      160.0,
      (screen.height - 230) * (63 / 88),
    );
    final cardWidth = math.min(
      math.min(screen.width * 0.85, 380.0),
      math.min(maxInnerWidth, maxCardWidthByHeight),
    );
    final activeUri = (_showingBack && _hasBack)
        ? widget.backImageUri
        : widget.imageUri;

    return Dialog(
      key: const Key('card-zoom-dialog'),
      backgroundColor: AppTheme.background.withValues(alpha: 0.92),
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppTheme.muted.withValues(alpha: 0.25)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.name,
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: AppTheme.foreground,
                            ),
                          ),
                          if (widget.subtitle != null &&
                              widget.subtitle!.trim().isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.subtitle!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: AppTheme.muted,
                              ),
                            ),
                          ],
                          if (widget.priceLabel != null &&
                              widget.priceLabel!.trim().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              widget.priceLabel!,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('card-zoom-close'),
                      tooltip: 'Fechar',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 4.0,
                    child: CardPicture(
                      activeUri,
                      key: ValueKey('${_showingBack ? 'back' : 'front'}:$activeUri'),
                      width: cardWidth,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    if (_hasBack)
                      FilledButton.icon(
                        key: const Key('card-zoom-flip'),
                        onPressed: () =>
                            setState(() => _showingBack = !_showingBack),
                        icon: const Icon(Icons.flip_camera_android_outlined),
                        label: const Text('Virar carta'),
                      ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Fechar'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Miniatura clicável de carta que abre [showCardZoomDialog] sem propagar o toque ao pai.
class ZoomableCardPicture extends StatelessWidget {
  const ZoomableCardPicture({
    super.key,
    required this.name,
    this.thumbnailUri,
    this.imageUri,
    this.backImageUri,
    this.subtitle,
    this.priceLabel,
    this.width = 64,
  });

  final String name;
  final String? thumbnailUri;
  final String? imageUri;
  final String? backImageUri;
  final String? subtitle;
  final String? priceLabel;
  final double width;

  @override
  Widget build(BuildContext context) {
    final previewUri = thumbnailUri ?? imageUri;
    final fullUri = imageUri ?? thumbnailUri;
    return Semantics(
      button: true,
      label: 'Ampliar imagem de $name',
      child: MouseRegion(
        cursor: SystemMouseCursors.zoomIn,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showCardZoomDialog(
              context,
              name: name,
              imageUri: fullUri,
              backImageUri: backImageUri,
              subtitle: subtitle,
              priceLabel: priceLabel,
            ),
            child: CardPicture(previewUri, width: width),
          ),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) {
    final usd = cardPrintUsdPrice(card);
    final subtitle =
        '${card.setName} · ${card.setCode.toUpperCase()} · #${card.collectorNumber}';
    final priceLabel = usd == null
        ? null
        : '${PriceService.formatUsd(usd)} (TCGplayer)';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              button: true,
              label: 'Ampliar imagem de ${card.displayName}',
              child: MouseRegion(
                cursor: SystemMouseCursors.zoomIn,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => showCardZoomDialog(
                    context,
                    name: card.displayName,
                    imageUri: card.imageUri ?? card.thumbnailUri,
                    backImageUri: extractBackImageUriFromData(card.raw),
                    subtitle: subtitle,
                    priceLabel: priceLabel,
                  ),
                  child: Column(
                    children: [
                      CardPicture(card.thumbnailUri, width: 100),
                      const SizedBox(height: 4),
                      const Row(
                        children: [
                          Icon(Icons.zoom_in, size: 16),
                          Text('Ampliar'),
                        ],
                      ),
                    ],
                  ),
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
                  if (usd != null)
                    Text(
                      PriceService.formatUsd(usd),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: AppTheme.accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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
}
