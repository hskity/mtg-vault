import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../domain/scan_draft.dart';
import '../../core/app_theme.dart';
import '../shared/card_widgets.dart';

/// Identity can appear before a printing is resolved. Unsaved results never get a count.
class ScannerResultCard extends StatelessWidget {
  const ScannerResultCard({
    super.key,
    this.draft,
    this.identity,
    this.printedTitle,
    this.photo,
    this.pending = false,
    this.saving = false,
    this.quantity = 0,
    this.onDetails,
    this.copyNotice,
    this.onUndo,
    this.nextPrompt = false,
    this.copyCount = 0,
  });
  final ScanDraft? draft;
  final String? identity, printedTitle, copyNotice;
  final Uint8List? photo;
  final bool pending, saving, nextPrompt;
  final int copyCount;
  final int quantity;
  final VoidCallback? onDetails, onUndo;

  static String editionLabel(ScanDraft d) {
    final card = d.selected;
    if (card == null) return 'Edição pendente';
    final prefix = d.printChoiceBasis == 'manual'
        ? 'Escolhida'
        : d.printChoiceBasis == 'exact_footer' && !d.needsPrintCheck
        ? 'Rodapé'
        : 'Conferir';
    return '$prefix · ${card.setCode.toUpperCase()} · #${card.collectorNumber}';
  }

  @override
  Widget build(BuildContext context) {
    final name =
        identity ??
        draft?.selected?.name ??
        draft?.recognizedName ??
        (draft != null ? 'Foto para revisão' : null);
    final observed = printedTitle ?? draft?.printedTitle;
    final bytes = photo ?? draft?.photo;
    return Semantics(
      liveRegion: true,
      child: Material(
        key: const ValueKey('scanner-result'),
        color: AppTheme.surface,
        child: InkWell(
          onTap: onDetails,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 42,
                  height: 58,
                  child: bytes == null
                      ? CardPicture(draft?.selected?.thumbnailUri, width: 42)
                      : Image.memory(
                          bytes,
                          fit: BoxFit.contain,
                          cacheWidth:
                              (42 * MediaQuery.devicePixelRatioOf(context))
                                  .ceil(),
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.style_outlined),
                        ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name ?? 'Aponte a carta inteira',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.1,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (observed != null && observed != name)
                        Text(
                          'Lido: $observed',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            height: 1.1,
                            color: AppTheme.muted,
                          ),
                        ),
                      Text(
                        pending
                            ? saving
                                  ? 'Salvando…'
                                  : 'Identidade reconhecida · buscando edição…'
                            : draft == null
                            ? 'Leitura contínua · detalhes no Menu'
                            : editionLabel(draft!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.1,
                          color: pending ? AppTheme.accent : AppTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (copyNotice != null)
                  SizedBox(
                    width: 64,
                    child: TextButton(
                      key: const ValueKey('copy-notice'),
                      onPressed: onUndo,
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$quantity×',
                            style: const TextStyle(fontSize: 11),
                          ),
                          Text(
                            copyNotice!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (name != null)
                  Tooltip(
                    message: pending
                        ? 'Ainda não salva'
                        : '$quantity leituras desta impressão, idioma e acabamento na sessão. Alterações afetam somente a última.',
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          pending ? '…' : '$quantity×',
                          key: const ValueKey('result-quantity'),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (nextPrompt && !pending)
                          const Text(
                            'PRÓXIMO',
                            style: TextStyle(
                              fontSize: 9,
                              color: Colors.greenAccent,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
