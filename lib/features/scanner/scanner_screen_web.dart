import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../domain/card_print.dart';
import '../../domain/deck.dart';
import '../../domain/deck_categorizer.dart';
import '../../recognition/ocr_service.dart';
import '../cards/search_screen.dart';

Uint8List? sessionThumbnail(Uint8List bytes) => null;

/// Versão Web do Scanner: redireciona para busca manual no Scryfall (câmera/OCR
/// nativo está disponível no app Android).
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    required this.store,
    required this.api,
    this.quick = false,
    this.ocr,
    this.targetDeckId,
    this.targetDeckName,
    this.targetDeckZone = DeckZone.mainboard,
  });

  final CollectionStore store;
  final ScryfallClient api;
  final bool quick;
  final OcrService? ocr;
  final int? targetDeckId;
  final String? targetDeckName;
  final DeckZone targetDeckZone;

  static void resetCameraCache() {}

  @override
  State<ScannerScreen> createState() => _ScannerScreenWebState();
}

class _ScannerScreenWebState extends State<ScannerScreen> {
  Future<void> _searchAndAdd() async {
    final deckId = widget.targetDeckId;
    if (deckId == null) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => SearchScreen(store: widget.store, api: widget.api),
        ),
      );
      return;
    }

    final picked = await Navigator.push<CardPrint>(
      context,
      MaterialPageRoute(
        builder: (_) => SearchScreen(
          store: widget.store,
          api: widget.api,
          selectOnly: true,
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final cats = DeckCategorizer.categorize(
      typeLine: picked.typeLine,
      oracleText: picked.oracleText,
      zone: widget.targetDeckZone,
    );
    await widget.store.addCardToDeck(
      DeckCard(
        deckId: deckId,
        scryfallId: picked.id,
        name: picked.displayName,
        setCode: picked.setCode,
        collectorNumber: picked.collectorNumber,
        zone: widget.targetDeckZone,
        primaryCategory: cats.first,
        categories: cats,
        imageUri: picked.imageUri,
        cardJson: jsonEncode(picked.raw),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          '${picked.displayName} adicionada em ${widget.targetDeckName ?? 'deck'}.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.targetDeckName;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          target != null
              ? 'Adicionar ao deck ($target)'
              : 'Scanner de Cartas',
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.document_scanner_outlined,
                  size: 64,
                  color: AppTheme.accent,
                ),
                const SizedBox(height: 16),
                Text(
                  'Scanner por câmera e OCR offline rodam no app Android.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  'No navegador, você pode buscar cartas pelo nome no Scryfall e adicioná-las diretamente à sua coleção ou deck.',
                  textAlign: TextAlign.center,
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: AppTheme.muted),
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: _searchAndAdd,
                  icon: const Icon(Icons.search),
                  label: Text(
                    target != null
                        ? 'Buscar carta para o deck'
                        : 'Buscar carta pelo nome',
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
