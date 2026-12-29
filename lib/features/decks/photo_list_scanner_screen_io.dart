import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/deck_categorizer.dart';
import '../../domain/multi_card_photo_service.dart';
import '../../recognition/ocr_service.dart';
import '../../recognition/printed_name_index.dart';
import '../shared/card_widgets.dart';
import 'multi_card_review_list.dart';

/// Captura foto da câmera ou seleciona imagem da galeria para detectar múltiplas cartas na mesa.
class PhotoListScannerScreen extends StatefulWidget {
  const PhotoListScannerScreen({
    super.key,
    this.photoService,
    this.ocrService,
    this.printedNameIndex,
    this.filesChannel,
    this.skipCameraInit = false,
  });

  final MultiCardPhotoService? photoService;
  final OcrService? ocrService;
  final PrintedNameIndex? printedNameIndex;
  final MethodChannel? filesChannel;
  final bool skipCameraInit;

  @override
  State<PhotoListScannerScreen> createState() => _PhotoListScannerScreenState();
}

class _PhotoListScannerScreenState extends State<PhotoListScannerScreen> {
  static const _bg = Color(0xFF0E1318);
  static const _surface = Color(0xFF151C24);
  static const _gold = Color(0xFFD4AF37);
  static const _defaultFilesChannel = MethodChannel(
    'br.com.henrique.mtg_vault/files',
  );

  late final MultiCardPhotoService _photoService =
      widget.photoService ?? MultiCardPhotoService();
  late final bool _ownsPhotoService = widget.photoService == null;
  late final OcrService _ocr = widget.ocrService ?? OcrService();
  late final bool _ownsOcr = widget.ocrService == null;

  CameraController? _camera;
  PrintedNameIndex? _printedNames;
  bool _initializing = true;
  bool _busy = false;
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
    if (widget.skipCameraInit) {
      _initializing = false;
    } else {
      _initCamera();
    }
  }

  Future<void> _warmPrintedNameIndex() async {
    final loaded = await MultiCardPhotoService.tryLoadPrintedNameIndex();
    if (mounted && _printedNames == null) {
      _printedNames = loaded;
    }
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _initializing = false;
            _error =
                'Nenhuma câmera encontrada. Você ainda pode escolher uma foto da galeria.';
          });
        }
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
          _error = 'Câmera indisponível ($error). Use a galeria abaixo.';
        });
      }
    }
  }

  @override
  void dispose() {
    _camera?.dispose();
    if (_ownsOcr) {
      _ocr.close();
    }
    if (_ownsPhotoService) {
      _photoService.dispose();
    }
    super.dispose();
  }

  Future<void> _processImageBytes(Uint8List bytes) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _previewBytes = bytes;
    });
    try {
      _printedNames ??= await MultiCardPhotoService.tryLoadPrintedNameIndex();
      final result = await _photoService.scanImageWithFallback(
        bytes,
        index: _printedNames,
        localOcrFallback: (raw) => _ocr.readFullImageText(raw),
      );
      if (!mounted) return;
      setState(() {
        _scanResult = result;
        _busy = false;
      });
      if (result.candidates.isEmpty) {
        showError(
          context,
          'Nenhuma carta identificada na foto. Adicione manualmente ou tente outra foto.',
        );
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.toString();
      });
      showError(context, error);
    }
  }

  Future<void> _captureFromCamera() async {
    final camera = _camera;
    if (camera == null || _busy) return;
    try {
      final file = await camera.takePicture();
      final bytes = await File(file.path).readAsBytes();
      await _processImageBytes(bytes);
    } catch (error) {
      if (mounted) {
        setState(() => _busy = false);
        showError(context, error);
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    try {
      final channel = widget.filesChannel ?? _defaultFilesChannel;
      final bytes = await channel.invokeMethod<Uint8List>('openImage');
      if (bytes == null || bytes.isEmpty || !mounted) return;
      await _processImageBytes(bytes);
    } catch (error) {
      if (mounted) {
        showError(context, error);
      }
    }
  }

  void _resetToCapture() {
    setState(() {
      _scanResult = null;
      _previewBytes = null;
      _error = null;
    });
  }

  void _onConfirmEntries(List<ParsedDeckEntry> entries) {
    Navigator.pop(context, entries);
  }

  Widget _buildHeaderPreview() {
    final bytes = _previewBytes;
    if (bytes == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _gold.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              bytes,
              width: 88,
              height: 62,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 88,
                height: 62,
                color: _bg,
                child: const Icon(Icons.image_outlined, color: _gold),
              ),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Foto selecionada',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                SizedBox(height: 2),
                Text(
                  'Toque em uma carta para editar nome ou edição.',
                  style: TextStyle(fontSize: 12, color: Color(0xFFA9B9C8)),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _busy ? null : _resetToCapture,
            child: const Text('Nova foto'),
          ),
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
        title: const Text('Escanear cartas na mesa'),
        actions: [
          if (result != null)
            TextButton.icon(
              onPressed: _busy ? null : _resetToCapture,
              icon: const Icon(Icons.photo_camera_outlined, size: 18),
              label: const Text('Nova foto'),
            ),
        ],
      ),
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : result != null
          ? MultiCardReviewList(
              key: ValueKey(result),
              initialCandidates: result.candidates,
              engine: result.engine,
              detectedRegions: result.detectedRegions,
              usedOfflineFallback: result.usedOfflineFallback,
              fallbackReason: result.fallbackReason,
              printedNames: _printedNames,
              headerPreview: _buildHeaderPreview(),
              onConfirm: _onConfirmEntries,
            )
          : Stack(
              children: [
                if (_camera != null && _camera!.value.isInitialized)
                  Positioned.fill(child: CameraPreview(_camera!))
                else
                  Positioned.fill(
                    child: Container(
                      color: _bg,
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 420),
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: _surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _gold.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.photo_library_outlined,
                                size: 48,
                                color: _gold,
                              ),
                              const SizedBox(height: 12),
                              const Text(
                                'Fotografe cartas na mesa ou selecione da galeria',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _error ??
                                    'O servidor detecta automaticamente cada carta na foto e extrai nomes e edições.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFFA9B9C8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_error != null &&
                    _camera != null &&
                    _camera!.value.isInitialized)
                  Positioned(
                    top: 12,
                    left: 16,
                    right: 16,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _surface.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _gold.withValues(alpha: 0.4)),
                      ),
                      child: Text(
                        _error!,
                        style: const TextStyle(fontSize: 12, color: _gold),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      decoration: BoxDecoration(
                        color: _bg.withValues(alpha: 0.92),
                        border: Border(
                          top: BorderSide(
                            color: _gold.withValues(alpha: 0.25),
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_busy) ...[
                            const LinearProgressIndicator(color: _gold),
                            const SizedBox(height: 8),
                            const Text(
                              'Detectando cartas na foto...',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: _gold,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 10),
                          ],
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.icon(
                                  onPressed:
                                      (_camera != null &&
                                          _camera!.value.isInitialized &&
                                          !_busy)
                                      ? _captureFromCamera
                                      : null,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: _gold,
                                    foregroundColor: _bg,
                                    minimumSize: const Size.fromHeight(48),
                                  ),
                                  icon: const Icon(Icons.camera_alt),
                                  label: const Text(
                                    'Capturar da câmera',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _busy ? null : _pickFromGallery,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _gold,
                                    side: BorderSide(
                                      color: _gold.withValues(alpha: 0.6),
                                    ),
                                    minimumSize: const Size.fromHeight(48),
                                  ),
                                  icon: const Icon(Icons.photo_library),
                                  label: const Text(
                                    'Escolher da galeria',
                                    overflow: TextOverflow.ellipsis,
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
              ],
            ),
    );
  }
}
