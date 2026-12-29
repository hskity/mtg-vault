/// Metadata for an active local Wi-Fi match room host.
class LocalRoomHostInfo {
  const LocalRoomHostInfo({
    required this.serverUrl,
    required this.code,
    required this.token,
    required this.port,
    required this.hostAddress,
    this.isLoopbackFallback = false,
  });

  final String serverUrl;
  final String code;
  final String token;
  final int port;
  final String hostAddress;
  final bool isLoopbackFallback;
}

/// Web stub: browsers cannot bind an embedded HTTP server.
class LocalMatchRoomHost {
  LocalMatchRoomHost({
    this.bindHost,
    this.port = 0,
    this.sseKeepAliveInterval = const Duration(seconds: 15),
  });

  final String? bindHost;
  final int port;
  final Duration sseKeepAliveInterval;

  static bool get isSupported => false;

  bool get isRunning => false;
  String? get serverUrl => null;
  String? get roomCode => null;
  String? get roomToken => null;
  int? get boundPort => null;
  int get version => 0;
  int get activeSseClients => 0;
  Map<String, dynamic> get currentState => const {};

  Future<LocalRoomHostInfo> start({
    required Map<String, dynamic> initialState,
    String updatedBy = 'Host',
  }) {
    throw UnsupportedError(
      'Host local nesta Wi-Fi não é suportado no navegador.',
    );
  }

  Future<void> stop() async {}
}
