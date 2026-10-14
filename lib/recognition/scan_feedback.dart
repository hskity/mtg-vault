import 'package:flutter/services.dart';

class ScanFeedback {
  static const channel = MethodChannel(
    'br.com.henrique.mtg_vault/scan_feedback',
  );
  static Future<void> accepted() async {
    try {
      await channel
          .invokeMethod<void>('beep')
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      /* Contador visual continua disponível. */
    }
    try {
      await HapticFeedback.lightImpact().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }
}
