import 'package:flutter/services.dart';

const MethodChannel _filesChannel = MethodChannel(
  'br.com.henrique.mtg_vault/files',
);

/// Abre [url] no navegador padrão do dispositivo via [MethodChannel].
Future<bool> openExternalUrl(String url) async {
  final trimmed = url.trim();
  final lower = trimmed.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return false;
  }
  try {
    final opened = await _filesChannel.invokeMethod<bool>('openUrl', {
      'url': trimmed,
    });
    return opened ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
