import 'dart:js_interop';

import 'companion_models.dart';

@JS('window.location.href')
external String get _windowLocationHref;

@JS('window.history.replaceState')
external void _replaceHistoryState(JSAny? state, String title, String url);

/// Keeps `?room=...` in sync with the browser address bar so F5 refreshes stay in the room.
void syncBrowserRoomUrl(RoomQrPayload? payload) {
  try {
    final current = Uri.tryParse(_windowLocationHref);
    if (current == null) return;
    final nextParams = Map<String, String>.from(current.queryParameters);
    if (payload == null) {
      nextParams.remove('room');
      nextParams.remove('code');
      nextParams.remove('server');
      nextParams.remove('token');
    } else {
      nextParams['room'] = payload.code.trim().toUpperCase();
      nextParams.remove('code');
      final cleanServer = payload.serverUrl?.trim() ?? '';
      if (cleanServer.isNotEmpty) {
        nextParams['server'] = cleanServer;
      } else {
        nextParams.remove('server');
      }
      final cleanToken = payload.token?.trim() ?? '';
      if (cleanToken.isNotEmpty) {
        nextParams['token'] = cleanToken;
      } else {
        nextParams.remove('token');
      }
    }
    final nextUri = Uri(
      scheme: current.scheme,
      userInfo: current.userInfo,
      host: current.host,
      port: current.hasPort ? current.port : null,
      path: current.path,
      queryParameters: nextParams.isEmpty ? null : nextParams,
      fragment: current.hasFragment ? current.fragment : null,
    );
    _replaceHistoryState(null, '', nextUri.toString());
  } catch (_) {}
}
