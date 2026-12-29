import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../domain/deck_categorizer.dart';
import '../../domain/multi_card_photo_service.dart';
import '../../recognition/printed_name_index.dart';
import '../shared/card_widgets.dart';
import 'multi_card_review_list.dart';

/// Versão Web da leitura de múltiplas cartas por foto da mesa/galeria,
/// com opção secundária de colar texto manualmente.
class PhotoListScannerScreen extends StatefulWidget {
  const PhotoListScannerScreen({
    super.key,
    this.photoService,
    this.printedNameIndex,
    this.pickImageBytes,
  });

  final MultiCardPhotoService? photoService;
  final PrintedNameIndex? printedNameIndex;
  final Future<Uint8List?> Function()? pickImageBytes;

  @override
  State<PhotoListScannerScreen> createState() => _PhotoListScannerScreenWebState();
}

class _PhotoListScannerScreenWebState extends State<PhotoListScannerScreen> {
  static const _bg = Color(0xFF0E1318);
  static const _surface = Color(0xFF151C24);
  static const _gold = Color(0xFFD4AF37);

  late final MultiCardPhotoService _photoService =
      widget.photoService ?? MultiCardPhotoService();
  late final bool _ownsPhotoService = widget.photoService == null;
  final _editor = TextEditingController();

  PrintedNameIndex? _printedNames;
  bool _busy = false;
  bool _showManualText = false;
  Uint8List? _previewBytes;
  MultiCardScanResult? _scanResult;
  String? _error;

  @override
  void initState() {
    super.initState();
    _printedNames = widget.printedNameIndex;
    if (_printedNames == null) {
      unawaited(_warmPrintedNameIndex());
    }
  }

  Future<void> _warmPrintedNameIndex() async {
    final loaded = await MultiCardPhotoService.tryLoadPrintedNameIndex();
    if (mounted && _printedNames == null) {
      _printedNames = loaded;
    }
  }

  @override
  void dispose() {
    _editor.dispose();
    if (_ownsPhotoService) {
      _photoService.dispose();
    }
    super.dispose();
  }

  Future<Uint8List?> _pickWebImageFile() async {
    final doc = globalContext['document'] as JSObject?;
    if (doc == null) return null;
    final input =
        doc.callMethod('createElement'.toJS, 'input'.toJS) as JSObject?;
    if (input == null) return null;

    input.setProperty('type'.toJS, 'file'.toJS);
    input.setProperty('accept'.toJS, 'image/*'.toJS);
    final style = input['style'] as JSObject?;
    style?.setProperty('display'.toJS, 'none'.toJS);

    final body = doc['body'] as JSObject?;
    body?.callMethod('appendChild'.toJS, input);

    final completer = Completer<Uint8List?>();
    var handledChange = false;
    JSFunction? focusListener;

    void cleanup() {
      if (focusListener != null) {
        try {
          globalContext.callMethod(
            'removeEventListener'.toJS,
            'focus'.toJS,
            focusListener,
          );
        } catch (_) {}
        focusListener = null;
      }
      try {
        input.callMethod('remove'.toJS);
      } catch (_) {}
    }

    void completeSafe(Uint8List? bytes) {
      if (!completer.isCompleted) {
        cleanup();
        completer.complete(bytes);
      }
    }

    input.setProperty(
      'onchange'.toJS,
      ((JSAny? _) {
        handledChange = true;
        try {
          final files = input['files'] as JSObject?;
          final length = (files?['length'] as JSNumber?)?.toDartInt ?? 0;
          if (files == null || length <= 0) {
            completeSafe(null);
            return;
          }
          final file = files.callMethod('item'.toJS, 0.toJS) as JSObject?;
          if (file == null) {
            completeSafe(null);
            return;
          }
          final readerCtor = globalContext['FileReader'] as JSFunction?;
          if (readerCtor == null) {
            completeSafe(null);
            return;
          }
          final reader = readerCtor.callAsConstructor<JSObject>();
          reader.setProperty(
            'onload'.toJS,
            ((JSAny? _) {
              try {
                final res = reader['result'];
                if (res != null && res.isA<JSArrayBuffer>()) {
                  final buf = (res as JSArrayBuffer).toDart;
                  completeSafe(buf.asUint8List());
                } else {
                  completeSafe(null);
                }
              } catch (_) {
                completeSafe(null);
              }
            }).toJS,
          );
          reader.setProperty(
            'onerror'.toJS,
            ((JSAny? _) => completeSafe(null)).toJS,
          );
          reader.callMethod('readAsArrayBuffer'.toJS, file);
        } catch (_) {
          completeSafe(null);
        }
      }).toJS,
    );

    input.setProperty(
      'oncancel'.toJS,
      ((JSAny? _) => completeSafe(null)).toJS,
    );

    focusListener = ((JSAny? _) {
      Future<void>.delayed(const Duration(milliseconds: 600), () {
        if (!handledChange && !completer.isCompleted) {
          final files = input['files'] as JSObject?;
          final length = (files?['length'] as JSNumber?)?.toDartInt ?? 0;
          if (length <= 0) {
            completeSafe(null);
          }
        }
      });
    }).toJS;
    globalContext.callMethod(
      'addEventListener'.toJS,
      'focus'.toJS,
      focusListener,
    );

    input.callMethod('click'.toJS);
    return completer.future;
  }

  Future<void> _choosePhoto() async {
    if (_busy) return;
    try {
      final bytes = widget.pickImageBytes != null
          ? await widget.pickImageBytes!()
          : await _pickWebImageFile();
      if (bytes == null || bytes.isEmpty || !mounted) return;
      await _scanPhotoBytes(bytes);
    } catch (error) {
      if (mounted) {
        showError(context, error);
      }
    }
  }

  Future<void> _scanPhotoBytes(Uint8List bytes) async {
    setState(() {
      _busy = true;
      _error = null;
      _previewBytes = bytes;
      _showManualText = false;
    });
    try {
      _printedNames ??= await MultiCardPhotoService.tryLoadPrintedNameIndex();
      final result = await _photoService.scanImageWithFallback(
        bytes,
        index: _printedNames,
      );
      if (!mounted) return;
      setState(() {
        _scanResult = result;
        _busy = false;
      });
      if (result.candidates.isEmpty) {
        showError(
          context,
          'Nenhuma carta identificada na foto. Adicione manualmente, envie outra foto ou cole o texto.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      final message = error is MultiCardScanException
          ? '${error.message} Se preferir, use "Colar texto manualmente".'
          : 'Não foi possível analisar a foto: $error';
      setState(() {
        _busy = false;
        _error = message;
      });
      showError(context, message);
    }
  }

  Future<void> _analyzeManualText() async {
    final text = _editor.text.trim();
    if (text.isEmpty) {
      showError(context, 'Cole ou digite ao menos uma carta.');
      return;
    }
    _printedNames ??= await MultiCardPhotoService.tryLoadPrintedNameIndex();
    final parsed = MultiCardPhotoService.parseTextList(
      text,
      index: _printedNames,
      engine: 'manual_text',
    );
    if (!mounted) return;
    if (parsed.candidates.isEmpty) {
      showError(context, 'Nenhuma carta válida encontrada no texto.');
      return;
    }
    setState(() {
      _error = null;
      _showManualText = false;
      _scanResult = parsed;
    });
  }

  void _onConfirmEntries(List<ParsedDeckEntry> entries) {
    Navigator.pop(context, entries);
  }

  Widget _buildUploadCard({required bool compact}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _gold.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (_previewBytes != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    _previewBytes!,
                    width: compact ? 64 : 84,
                    height: compact ? 48 : 64,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: compact ? 64 : 84,
                      height: compact ? 48 : 64,
                      color: _bg,
                      child: const Icon(Icons.image_outlined, color: _gold),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ] else ...[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: _gold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.add_photo_alternate_outlined,
                    color: _gold,
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Foto das cartas na mesa',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 3),
                      const Text(
                        'Envie uma foto da mesa ou galeria para reconhecer todas as cartas automaticamente.',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFFA9B9C8),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _choosePhoto,
                style: FilledButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: _bg,
                ),
                icon: const Icon(Icons.upload_file),
                label: const Text('Escolher foto da mesa / galeria'),
              ),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() => _showManualText = !_showManualText),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _showManualText
                      ? _gold
                      : const Color(0xFFF8F3E8),
                  side: BorderSide(
                    color: _showManualText
                        ? _gold
                        : Colors.white.withValues(alpha: 0.24),
                  ),
                ),
                icon: Icon(
                  _showManualText ? Icons.expand_less : Icons.edit_note,
                ),
                label: const Text('Colar texto manualmente'),
              ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(color: _gold),
            const SizedBox(height: 6),
            const Text(
              'Enviando e detectando cartas na foto...',
              style: TextStyle(fontSize: 12, color: _gold),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Colors.redAccent.withValues(alpha: 0.35),
                ),
              ),
              child: Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFFCA5A5)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final result = _scanResult;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        title: const Text('Escanear cartas por foto'),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildUploadCard(compact: result != null && !_showManualText),
          if (_showManualText)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Cole ou digite a lista de cartas para revisar e importar:',
                      style: TextStyle(fontSize: 13, color: Color(0xFFA9B9C8)),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: TextField(
                        controller: _editor,
                        autofocus: true,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          hintText: '1 Sol Ring\n1 Arcane Signet\n...',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: _analyzeManualText,
                      style: FilledButton.styleFrom(
                        backgroundColor: _gold,
                        foregroundColor: _bg,
                        minimumSize: const Size.fromHeight(46),
                      ),
                      icon: const Icon(Icons.playlist_add_check),
                      label: const Text('Revisar lista colada'),
                    ),
                  ],
                ),
              ),
            )
          else if (result != null)
            Expanded(
              child: MultiCardReviewList(
                key: ValueKey(result),
                initialCandidates: result.candidates,
                engine: result.engine,
                detectedRegions: result.detectedRegions,
                usedOfflineFallback: result.usedOfflineFallback,
                fallbackReason: result.fallbackReason,
                printedNames: _printedNames,
                onConfirm: _onConfirmEntries,
              ),
            )
          else
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Envie uma foto das cartas espalhadas na mesa para reconhecer todas de uma vez, ou toque em "Colar texto manualmente".',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
