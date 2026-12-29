import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Abre [url] em uma nova aba do navegador (`_blank`, `noopener,noreferrer`).
Future<bool> openExternalUrl(String url) async {
  final trimmed = url.trim();
  final lower = trimmed.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return false;
  }
  try {
    final win = globalContext['window'];
    final target = (win is JSObject) ? win : globalContext;
    target.callMethod(
      'open'.toJS,
      trimmed.toJS,
      '_blank'.toJS,
      'noopener,noreferrer'.toJS,
    );
    return true;
  } catch (_) {
    return false;
  }
}
