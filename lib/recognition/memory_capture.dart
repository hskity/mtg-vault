import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'frame_quality.dart';

class CameraFrame {
  CameraFrame(this.image, this.rotation, this.at);
  final CameraImage image;
  final int rotation;
  final Duration at;
  bool get usable =>
      image.planes.length == 3 && image.width <= 4096 && image.height <= 4096;
  Map<String, Object> input(Map<String, Object> guide) => {
    ...guide,
    'imageWidth': image.width,
    'imageHeight': image.height,
    'rotation': rotation,
    'planes': [
      for (final p in image.planes)
        {
          'bytes': p.bytes,
          'rowStride': p.bytesPerRow,
          'pixelStride': p.bytesPerPixel ?? 1,
        },
    ],
  };
}

class MemoryReadPlan {
  const MemoryReadPlan({
    this.titleNames = const [],
    this.singleVerifiedPrint = false,
  });
  final List<String> titleNames;
  final bool singleVerifiedPrint;
}

typedef MemoryPrepared =
    Future<MemoryReadPlan> Function(FrameSample sample, Uint8List thumbnail);

class MemoryImageBridge {
  static const channel = MethodChannel('br.com.henrique.mtg_vault/scan_image');
  Future<Map<String, dynamic>> prepare(Map<String, Object> input) async =>
      Map<String, dynamic>.from(
        (await channel.invokeMapMethod<String, dynamic>('prepare', input))!,
      );
  Future<Map<String, dynamic>> recognize(
    int handle,
    String region, {
    int rotation = 0,
    String script = 'latin',
  }) async => Map<String, dynamic>.from(
    (await channel.invokeMapMethod<String, dynamic>('recognize', {
      'handle': handle,
      'region': region,
      'rotation': rotation,
      'script': script,
    }))!,
  );
  Future<void> release(int handle) =>
      channel.invokeMethod('release', {'handle': handle});
}
