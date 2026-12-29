import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../../core/app_theme.dart';
import 'companion_models.dart';

/// Lightweight QR scanner screen for joining a live multiplayer match room.
class RoomQrScannerScreen extends StatefulWidget {
  const RoomQrScannerScreen({super.key});

  @override
  State<RoomQrScannerScreen> createState() => _RoomQrScannerScreenState();
}

class _RoomQrScannerScreenState extends State<RoomQrScannerScreen> {
  static const _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  final BarcodeScanner _scanner = BarcodeScanner(
    formats: const [BarcodeFormat.qrCode],
  );
  final TextEditingController _manualCodeCtrl = TextEditingController();

  CameraController? _camera;
  bool _initializing = true;
  bool _processingFrame = false;
  bool _resolved = false;
  bool _torchOn = false;
  DateTime _lastScanAt = DateTime.fromMillisecondsSinceEpoch(0);
  String? _statusMessage;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initCamera();
  }

  Future<void> _initCamera() async {
    if (kIsWeb) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error =
            'Leitura de QR por câmera está disponível no app Android. Digite o código abaixo.';
      });
      return;
    }

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _error = 'Nenhuma câmera encontrada neste dispositivo.';
        });
        return;
      }

      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        back,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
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

      await controller.startImageStream(_onCameraImage);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _error = 'Não foi possível iniciar a câmera: $error';
      });
    }
  }

  Future<void> _onCameraImage(CameraImage image) async {
    if (_resolved || _processingFrame || !mounted) return;
    final now = DateTime.now();
    if (now.difference(_lastScanAt) < const Duration(milliseconds: 220)) {
      return;
    }
    final controller = _camera;
    if (controller == null || !controller.value.isInitialized) return;

    _processingFrame = true;
    _lastScanAt = now;

    try {
      final input = _toInputImage(image, controller);
      if (input == null) return;
      final barcodes = await _scanner.processImage(input);
      if (!mounted || _resolved) return;

      for (final barcode in barcodes) {
        final raw = barcode.rawValue ?? barcode.displayValue ?? '';
        final payload = RoomQrCodec.parse(raw);
        if (payload != null) {
          _resolved = true;
          try {
            if (controller.value.isStreamingImages) {
              await controller.stopImageStream();
            }
          } catch (_) {}
          if (mounted) {
            Navigator.pop(context, payload);
          }
          return;
        }
      }

      if (barcodes.isNotEmpty && mounted) {
        setState(() {
          _statusMessage = 'QR Code não pertence a uma sala do MTG Vault.';
        });
      }
    } catch (_) {
      // Ignore transient ML Kit frame errors and keep scanning.
    } finally {
      _processingFrame = false;
    }
  }

  InputImage? _toInputImage(CameraImage image, CameraController controller) {
    final camera = controller.description;
    final sensorOrientation = camera.sensorOrientation;
    InputImageRotation? rotation;

    if (!kIsWeb && Platform.isIOS) {
      rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    } else if (!kIsWeb && Platform.isAndroid) {
      var compensation = _orientations[controller.value.deviceOrientation];
      if (compensation == null) return null;
      if (camera.lensDirection == CameraLensDirection.front) {
        compensation = (sensorOrientation + compensation) % 360;
      } else {
        compensation = (sensorOrientation - compensation + 360) % 360;
      }
      rotation = InputImageRotationValue.fromRawValue(compensation);
    }
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;

    if (!kIsWeb &&
        Platform.isAndroid &&
        format != InputImageFormat.nv21 &&
        format != InputImageFormat.yuv_420_888) {
      return null;
    }
    if (!kIsWeb && Platform.isIOS && format != InputImageFormat.bgra8888) {
      return null;
    }

    if (image.planes.isEmpty) return null;

    if (image.planes.length == 1) {
      final plane = image.planes.first;
      return InputImage.fromBytes(
        bytes: plane.bytes,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: format,
          bytesPerRow: plane.bytesPerRow,
        ),
      );
    }

    if (image.planes.length >= 3) {
      final nv21 = _yuv420ToNv21(image);
      return InputImage.fromBytes(
        bytes: nv21,
        metadata: InputImageMetadata(
          size: Size(image.width.toDouble(), image.height.toDouble()),
          rotation: rotation,
          format: InputImageFormat.nv21,
          bytesPerRow: image.width,
        ),
      );
    }

    return null;
  }

  Uint8List _yuv420ToNv21(CameraImage image) {
    final width = image.width;
    final height = image.height;
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final out = Uint8List(width * height + (width * height ~/ 2));
    var dst = 0;
    for (var y = 0; y < height; y++) {
      final rowStart = y * yPlane.bytesPerRow;
      out.setRange(dst, dst + width, yPlane.bytes, rowStart);
      dst += width;
    }

    final uvHeight = height ~/ 2;
    final uvWidth = width ~/ 2;
    final uPixelStride = uPlane.bytesPerPixel ?? 1;
    final vPixelStride = vPlane.bytesPerPixel ?? 1;
    for (var y = 0; y < uvHeight; y++) {
      final uRow = y * uPlane.bytesPerRow;
      final vRow = y * vPlane.bytesPerRow;
      for (var x = 0; x < uvWidth; x++) {
        out[dst++] = vPlane.bytes[vRow + x * vPixelStride];
        out[dst++] = uPlane.bytes[uRow + x * uPixelStride];
      }
    }
    return out;
  }

  Future<void> _toggleTorch() async {
    final controller = _camera;
    if (controller == null || !controller.value.isInitialized) return;
    final next = !_torchOn;
    try {
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) {
        setState(() => _torchOn = next);
      }
    } catch (_) {}
  }

  void _submitManualCode() {
    final parsed = RoomQrCodec.parse(_manualCodeCtrl.text);
    if (parsed == null) {
      setState(() {
        _statusMessage = 'Informe um código válido (ex: AB12CD) ou link mtgvault://.';
      });
      return;
    }
    Navigator.pop(context, parsed);
  }

  @override
  void dispose() {
    _resolved = true;
    final controller = _camera;
    _camera = null;
    if (controller != null) {
      if (controller.value.isStreamingImages) {
        unawaited(controller.stopImageStream().catchError((_) {}));
      }
      unawaited(controller.dispose().catchError((_) {}));
    }
    unawaited(_scanner.close().catchError((_) {}));
    _manualCodeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _camera;
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Escanear QR Code'),
        actions: [
          if (controller != null && controller.value.isInitialized)
            IconButton(
              tooltip: _torchOn ? 'Desligar lanterna' : 'Ligar lanterna',
              onPressed: _toggleTorch,
              icon: Icon(_torchOn ? Icons.flash_on : Icons.flash_off),
            ),
        ],
      ),
      body: _initializing
          ? const Center(child: CircularProgressIndicator())
          : _error != null || controller == null
          ? Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(
                    Icons.qr_code_scanner,
                    size: 56,
                    color: AppTheme.accent,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    _error ?? 'Câmera indisponível.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.muted),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _manualCodeCtrl,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Código ou link da sala',
                      hintText: 'Ex: AB12CD',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _submitManualCode(),
                  ),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _statusMessage!,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _submitManualCode,
                    child: const Text('Conectar'),
                  ),
                ],
              ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(controller),
                Center(
                  child: Container(
                    width: 240,
                    height: 240,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppTheme.accent,
                        width: 3,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 32,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.background.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      _statusMessage ??
                          'Aponte a câmera para o QR Code exibido na Sala Ao Vivo.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppTheme.foreground,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
