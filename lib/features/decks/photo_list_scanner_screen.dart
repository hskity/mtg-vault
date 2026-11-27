import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../domain/deck_categorizer.dart';
import '../../recognition/ocr_service.dart';
import '../shared/card_widgets.dart';

/// Captura foto de uma lista de cartas (impressa ou na tela) e extrai as linhas via OCR.
class PhotoListScannerScreen extends StatefulWidget {
  const PhotoListScannerScreen({super.key});

  @override
  State<PhotoListScannerScreen> createState() => _PhotoListScannerScreenState();
}

class _PhotoListScannerScreenState extends State<PhotoListScannerScreen> {
  CameraController? _camera;
  final _ocr = OcrService();
  final _editor = TextEditingController();
  bool _initializing = true;
  bool _busy = false;
  bool _captured = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    if (kIsWeb) {
      setState(() {
        _initializing = false;
        _captured = true;
        _error = 'Captura direta por foto está disponível no app Android. Cole o texto abaixo se preferir.';
      });
      return;
    }
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        setState(() {
          _initializing = false;
          _error = 'Nenhuma câmera encontrada.';
        });
        return;
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _initializing = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _initializing = false;
          _error = 'Erro ao abrir câmera: $error';
        });
      }
    }
  }

  @override
  void dispose() {
    _camera?.dispose();
    _ocr.close();
    _editor.dispose();
    super.dispose();
  }

  Future<void> _takeAndRead() async {
    final camera = _camera;
    if (camera == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await camera.takePicture();
      final bytes = await File(file.path).readAsBytes();
      final rawText = await _ocr.readFullImageText(bytes);
      final parsed = DeckListCodec.parseOcrText(rawText);
      final formatted = parsed.isNotEmpty
          ? parsed
                .map(
                  (e) =>
                      '${e.quantity} ${e.name}${e.setCode != null ? ' (${e.setCode!.toUpperCase()})' : ''}',
                )
                .join('\n')
          : rawText;
      if (!mounted) return;
      _editor.text = formatted;
      setState(() {
        _captured = true;
        _busy = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, error);
      }
    }
  }

  void _confirm() {
    final entries = DeckListCodec.parseOcrText(_editor.text);
    if (entries.isEmpty) {
      showError(context, 'Nenhuma carta válida encontrada na lista.');
      return;
    }
    Navigator.pop(context, entries);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Escanear lista por foto'),
        actions: [
          if (_captured && _camera != null)
            TextButton(
              onPressed: () => setState(() => _captured = false),
              child: const Text('Nova foto'),
            ),
        ],
      ),
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : _captured
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppTheme.accent),
                      ),
                    ),
                  const Text(
                    'Revise as linhas reconhecidas antes de importar:',
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: TextField(
                      controller: _editor,
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '1 Sol Ring\n1 Arcane Signet\n...',
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _confirm,
                    icon: const Icon(Icons.check),
                    label: const Text('Importar cartas reconhecidas'),
                  ),
                ],
              ),
            )
          : Stack(
              children: [
                if (_camera != null)
                  Positioned.fill(child: CameraPreview(_camera!))
                else if (_error != null)
                  Center(child: Text(_error!)),
                Positioned(
                  bottom: 28,
                  left: 24,
                  right: 24,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _takeAndRead,
                    icon: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.camera_alt),
                    label: Text(
                      _busy ? 'Lendo lista...' : 'Fotografar e reconhecer lista',
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
