import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'room_state_patch.dart';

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

/// Ephemeral, token-protected in-memory HTTP + SSE host for local store/home Wi-Fi play.
///
/// Only exposes `/health` and `/rooms/<CODE>*` for a single match in memory —
/// zero filesystem access, zero user database, and mandatory `X-Room-Token`
/// (or `?token=`) authentication on every room request.
class LocalMatchRoomHost {
  LocalMatchRoomHost({
    this.bindHost,
    this.port = 0,
    this.sseKeepAliveInterval = const Duration(seconds: 15),
  });

  static const _codeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const _maxBodyBytes = 1024 * 1024; // 1 MiB

  final String? bindHost;
  final int port;
  final Duration sseKeepAliveInterval;

  final Random _secureRandom = Random.secure();
  final Set<_LocalSseClient> _sseClients = {};

  HttpServer? _server;
  String? _serverUrl;
  String? _roomCode;
  String? _roomToken;
  Map<String, dynamic> _state = const {};
  int _version = 0;
  String _updatedBy = 'Host';
  int _updatedAt = 0;
  bool _stopping = false;

  static bool get isSupported => true;

  bool get isRunning => _server != null && !_stopping;
  String? get serverUrl => _serverUrl;
  String? get roomCode => _roomCode;
  String? get roomToken => _roomToken;
  int? get boundPort => _server?.port;
  int get version => _version;
  int get activeSseClients => _sseClients.length;
  Map<String, dynamic> get currentState => deepCopyRoomState(_state);

  Future<LocalRoomHostInfo> start({
    required Map<String, dynamic> initialState,
    String updatedBy = 'Host',
  }) async {
    await stop();
    _stopping = false;

    final bindAddress = bindHost != null && bindHost!.trim().isNotEmpty
        ? InternetAddress(bindHost!.trim())
        : InternetAddress.anyIPv4;
    final server = await HttpServer.bind(bindAddress, port);

    try {
      final String hostAddress;
      final bool loopbackFallback;
      if (bindHost != null && bindHost!.trim().isNotEmpty) {
        hostAddress = bindHost!.trim();
        loopbackFallback = hostAddress == '127.0.0.1';
      } else {
        final discovered = await discoverLanIpv4();
        if (discovered != null) {
          hostAddress = discovered;
          loopbackFallback = false;
        } else {
          hostAddress = '127.0.0.1';
          loopbackFallback = true;
        }
      }

      _server = server;
      _roomCode = _generateCode();
      _roomToken = _generateToken();
      _state = deepCopyRoomState(initialState);
      _version = 1;
      _updatedBy = updatedBy.trim().isEmpty ? 'Host' : updatedBy.trim();
      _updatedAt = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      _serverUrl = 'http://$hostAddress:${server.port}';

      server.listen(
        (request) {
          unawaited(_handleRequest(request));
        },
        onError: (_) {},
      );

      return LocalRoomHostInfo(
        serverUrl: _serverUrl!,
        code: _roomCode!,
        token: _roomToken!,
        port: server.port,
        hostAddress: hostAddress,
        isLoopbackFallback: loopbackFallback,
      );
    } catch (_) {
      await server.close(force: true);
      rethrow;
    }
  }

  Future<void> stop() async {
    _stopping = true;
    final clients = _sseClients.toList(growable: false);
    _sseClients.clear();
    for (final client in clients) {
      await client.close();
    }
    final server = _server;
    _server = null;
    _serverUrl = null;
    _roomCode = null;
    _roomToken = null;
    _state = const {};
    _version = 0;
    if (server != null) {
      await server.close(force: true);
    }
  }

  String _generateCode() => List.generate(
    6,
    (_) => _codeAlphabet[_secureRandom.nextInt(_codeAlphabet.length)],
  ).join();

  String _generateToken() {
    final bytes = List<int>.generate(24, (_) => _secureRandom.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static Future<String?> discoverLanIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
        includeLoopback: false,
      );
      String? bestIp;
      var bestScore = -10000;
      for (final iface in interfaces) {
        final ifaceName = iface.name.toLowerCase();
        for (final addr in iface.addresses) {
          if (addr.isLoopback || addr.isLinkLocal) continue;
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          final score = _scoreLanCandidate(ifaceName, ip);
          if (score > bestScore) {
            bestScore = score;
            bestIp = ip;
          }
        }
      }
      return bestIp;
    } catch (_) {
      return null;
    }
  }

  static int _scoreLanCandidate(String ifaceName, String ip) {
    var score = 0;
    if (ifaceName.startsWith('wlan') ||
        ifaceName.startsWith('wl') ||
        ifaceName.contains('wifi') ||
        ifaceName.startsWith('ap') ||
        ifaceName.startsWith('swlan')) {
      score += 100;
    } else if (ifaceName.startsWith('en') || ifaceName.startsWith('eth')) {
      score += 80;
    } else if (ifaceName.startsWith('rmnet') ||
        ifaceName.startsWith('ccmni') ||
        ifaceName.startsWith('pdp')) {
      score -= 100;
    } else if (ifaceName.startsWith('tun') ||
        ifaceName.startsWith('tap') ||
        ifaceName.startsWith('ppp') ||
        ifaceName.startsWith('wg') ||
        ifaceName.startsWith('docker') ||
        ifaceName.startsWith('veth') ||
        ifaceName.startsWith('br-')) {
      score -= 80;
    }

    if (ip.startsWith('192.168.')) {
      score += 40;
    } else if (ip.startsWith('10.')) {
      score += 30;
    } else if (_is172Private(ip)) {
      score += 25;
    } else if (ip.startsWith('100.')) {
      score -= 30;
    }
    return score;
  }

  static bool _is172Private(String ip) {
    if (!ip.startsWith('172.')) return false;
    final parts = ip.split('.');
    if (parts.length < 2) return false;
    final second = int.tryParse(parts[1]);
    return second != null && second >= 16 && second <= 31;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method == 'OPTIONS') {
        _applyCorsHeaders(response);
        response.statusCode = HttpStatus.ok;
        response.headers.contentLength = 0;
        await response.close();
        return;
      }

      var path = request.uri.path.trim();
      if (path != '/' && path.endsWith('/')) {
        path = path.substring(0, path.length - 1);
      }

      if (path == '/health' && request.method == 'GET') {
        await _sendJson(response, HttpStatus.ok, const {
          'ok': true,
          'local_host': true,
        });
        return;
      }

      if (path == '/rooms' || path.startsWith('/rooms/')) {
        if (!_isAuthorized(request)) {
          await _sendJson(response, HttpStatus.unauthorized, const {
            'error': 'Token da sala inválido ou ausente.',
          });
          return;
        }
        final activeCode = _roomCode;
        if (activeCode == null || !path.startsWith('/rooms/')) {
          await _sendJson(response, HttpStatus.notFound, const {
            'error': 'Sala de partida não encontrada.',
          });
          return;
        }
        final rest = path.substring('/rooms/'.length);
        final parts = rest.split('/');
        if (parts.isEmpty || parts.length > 2) {
          await _sendJson(response, HttpStatus.notFound, const {
            'error': 'Rota não encontrada.',
          });
          return;
        }
        final reqCode = parts[0].trim().toUpperCase();
        if (reqCode != activeCode) {
          await _sendJson(response, HttpStatus.notFound, const {
            'error': 'Sala de partida não encontrada.',
          });
          return;
        }

        if (parts.length == 2) {
          if (parts[1] == 'events' && request.method == 'GET') {
            await _handleSse(request);
            return;
          }
          await _sendJson(response, HttpStatus.notFound, const {
            'error': 'Rota não encontrada.',
          });
          return;
        }

        switch (request.method) {
          case 'GET':
            await _sendJson(response, HttpStatus.ok, _snapshotPayload());
          case 'PUT':
            await _handlePut(request);
          case 'PATCH':
            await _handlePatch(request);
          default:
            await _sendJson(response, HttpStatus.methodNotAllowed, const {
              'error': 'Método não permitido.',
            });
        }
        return;
      }

      await _sendJson(response, HttpStatus.notFound, const {
        'error': 'Rota não encontrada.',
      });
    } catch (_) {
      try {
        await _sendJson(response, HttpStatus.internalServerError, const {
          'error': 'Erro interno no host local.',
        });
      } catch (_) {}
    }
  }

  bool _isAuthorized(HttpRequest request) {
    final expected = _roomToken;
    if (expected == null || expected.isEmpty) return false;
    final headerToken = request.headers.value('x-room-token')?.trim();
    final queryToken = request.uri.queryParameters['token']?.trim();
    final provided = (headerToken != null && headerToken.isNotEmpty)
        ? headerToken
        : queryToken;
    if (provided == null || provided.isEmpty) return false;
    return _constantTimeEquals(provided, expected);
  }

  static bool _constantTimeEquals(String a, String b) {
    final bytesA = utf8.encode(a);
    final bytesB = utf8.encode(b);
    if (bytesA.length != bytesB.length) return false;
    var diff = 0;
    for (var i = 0; i < bytesA.length; i++) {
      diff |= bytesA[i] ^ bytesB[i];
    }
    return diff == 0;
  }

  Future<Map<String, dynamic>?> _readJsonBody(HttpRequest request) async {
    final contentLength = request.contentLength;
    if (contentLength > _maxBodyBytes) return null;
    final chunks = <int>[];
    await for (final chunk in request) {
      if (chunks.length + chunk.length > _maxBodyBytes) {
        return null;
      }
      chunks.addAll(chunk);
    }
    if (chunks.isEmpty) return null;
    try {
      final decoded = jsonDecode(utf8.decode(chunks));
      return decoded is Map<String, dynamic>
          ? decoded
          : (decoded is Map ? decoded.cast<String, dynamic>() : null);
    } catch (_) {
      return null;
    }
  }

  Future<void> _handlePut(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final rawState = body?['state'];
    if (body == null || rawState is! Map) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'error': 'Estado da sala inválido.',
      });
      return;
    }
    final nextState = deepCopyRoomState(rawState.cast<String, dynamic>());
    final rawUser = body['username']?.toString().trim() ?? '';
    _state = nextState;
    _version += 1;
    _updatedBy = rawUser.isEmpty ? 'Jogador' : rawUser;
    _updatedAt = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

    final snapshot = _snapshotPayload();
    _broadcastSse(snapshot);
    await _sendJson(request.response, HttpStatus.ok, snapshot);
  }

  Future<void> _handlePatch(HttpRequest request) async {
    final body = await _readJsonBody(request);
    if (body == null) {
      await _sendJson(request.response, HttpStatus.badRequest, const {
        'error': 'JSON inválido.',
      });
      return;
    }
    final Map<String, dynamic> nextState;
    try {
      nextState = applyRoomStatePatch(_state, body);
    } on RoomConflictException catch (err) {
      await _sendJson(request.response, HttpStatus.conflict, {
        'error': err.message,
      });
      return;
    } on FormatException catch (err) {
      await _sendJson(request.response, HttpStatus.badRequest, {
        'error': err.message,
      });
      return;
    }

    final rawUser = body['username']?.toString().trim() ?? '';
    _state = nextState;
    _version += 1;
    _updatedBy = rawUser.isEmpty ? 'Jogador' : rawUser;
    _updatedAt = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;

    final snapshot = _snapshotPayload();
    _broadcastSse(snapshot);
    await _sendJson(request.response, HttpStatus.ok, snapshot);
  }

  Future<void> _handleSse(HttpRequest request) async {
    if (_stopping) return;
    final response = request.response;
    _applyCorsHeaders(response);
    response.statusCode = HttpStatus.ok;
    response.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    response.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
    response.bufferOutput = false;

    late final _LocalSseClient client;
    client = _LocalSseClient(
      response: response,
      keepAliveInterval: sseKeepAliveInterval,
      onDisconnect: _removeSseClient,
    );
    _sseClients.add(client);
    client.start();
    client.sendEvent('state', jsonEncode(_snapshotPayload()));
  }

  void _removeSseClient(_LocalSseClient client) {
    _sseClients.remove(client);
    unawaited(client.close());
  }

  void _broadcastSse(Map<String, dynamic> snapshot) {
    if (_sseClients.isEmpty) return;
    final serialized = jsonEncode(snapshot);
    for (final client in _sseClients.toList(growable: false)) {
      client.sendEvent('state', serialized);
    }
  }

  Map<String, dynamic> _snapshotPayload() => {
    'code': _roomCode ?? '',
    'state': deepCopyRoomState(_state),
    'version': _version,
    'updated_by': _updatedBy,
    'updated_at': _updatedAt,
  };

  static void _applyCorsHeaders(HttpResponse response) {
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Authorization, Content-Type, X-Room-Token',
    );
    response.headers.set(
      'Access-Control-Allow-Methods',
      'GET, PUT, PATCH, OPTIONS',
    );
  }

  static Future<void> _sendJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    final bytes = utf8.encode(jsonEncode(body));
    _applyCorsHeaders(response);
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.headers.contentLength = bytes.length;
    response.add(bytes);
    await response.close();
  }
}

class _LocalSseClient {
  _LocalSseClient({
    required this.response,
    required this.keepAliveInterval,
    required this.onDisconnect,
  });

  final HttpResponse response;
  final Duration keepAliveInterval;
  final void Function(_LocalSseClient) onDisconnect;

  Timer? _keepAliveTimer;
  Future<void> _writeChain = Future<void>.value();
  bool _closed = false;

  void start() {
    _keepAliveTimer = Timer.periodic(keepAliveInterval, (_) {
      sendComment('keep-alive');
    });
    unawaited(
      response.done
          .whenComplete(() {
            if (!_closed) onDisconnect(this);
          })
          .catchError((_) {
            if (!_closed) onDisconnect(this);
          }),
    );
  }

  void sendEvent(String eventName, String jsonData) {
    _enqueue('event: $eventName\ndata: $jsonData\n\n');
  }

  void sendComment(String comment) {
    _enqueue(': $comment\n\n');
  }

  void _enqueue(String chunk) {
    if (_closed) return;
    final bytes = utf8.encode(chunk);
    _writeChain = _writeChain
        .then((_) async {
          if (_closed) return;
          response.add(bytes);
          await response.flush();
        })
        .catchError((_) {
          if (!_closed) onDisconnect(this);
        });
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _keepAliveTimer?.cancel();
    _keepAliveTimer = null;
    try {
      await _writeChain;
    } catch (_) {}
    try {
      await response.close();
    } catch (_) {}
  }
}
