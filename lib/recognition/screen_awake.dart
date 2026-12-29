import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract final class ScreenAwake {
  static const channel = MethodChannel(
    'br.com.henrique.mtg_vault/screen_awake',
  );
  static Future<void> setEnabled(bool enabled) async {
    if (kIsWeb) return;
    try {
      await channel.invokeMethod<void>('setEnabled', {'enabled': enabled});
    } on MissingPluginException {
      /* Desktop tests have no Android window. */
    } on PlatformException {
      /* Screen controls remain usable if unavailable. */
    } catch (_) {
      /* Never block leaving the scanner. */
    }
  }
}
