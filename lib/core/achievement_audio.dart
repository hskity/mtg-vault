import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Plays achievement sound effects safely across Android, Web, and headless tests.
abstract final class AchievementAudio {
  static const pakalSoundAsset = 'audio/pakal.wav';
  static const pakalSoundAssets = [
    'audio/pakal_1.ogg',
    'audio/pakal_2.ogg',
    'audio/pakal_3.ogg',
    'audio/pakal_4.ogg',
    'audio/pakal_5.ogg',
  ];
  static final _random = Random();
  static const _globalMethodChannel = MethodChannel(
    'xyz.luan/audioplayers.global',
  );

  static AudioPlayer? _player;

  /// Optional test hook invoked whenever an achievement sound is requested.
  @visibleForTesting
  static Future<void> Function(String asset)? debugOnPlay;

  static Future<void> playAsset(String assetPath) async {
    var normalized = assetPath.startsWith('assets/')
        ? assetPath.substring('assets/'.length)
        : assetPath;
    if (normalized == pakalSoundAsset) {
      normalized = pakalSoundAssets[_random.nextInt(pakalSoundAssets.length)];
    }
    final hook = debugOnPlay;
    if (hook != null) {
      try {
        await hook(normalized);
      } catch (_) {}
      return;
    }
    try {
      if (_player == null && !kIsWeb) {
        // Probe platform plugin availability before touching AudioPlayer.global,
        // whose EventChannel broadcast stream reports MissingPluginException
        // via FlutterError in headless widget tests.
        await _globalMethodChannel.invokeMethod<void>('init');
      }
      final player = _player ??= AudioPlayer();
      await player.stop().catchError((_) {});
      await player.play(AssetSource(normalized));
    } catch (_) {
      _player = null;
      // Headless widget tests or platforms without audio plugins should never crash.
    }
  }

  static Future<void> playPakal() => playAsset(pakalSoundAsset);

  @visibleForTesting
  static Future<void> resetForTest() async {
    debugOnPlay = null;
    final player = _player;
    _player = null;
    if (player != null) {
      try {
        await player.dispose();
      } catch (_) {}
    }
  }
}
