import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api_cache.dart';
import 'collection_store.dart';
import 'trade_client.dart';

class SyncSession {
  const SyncSession({
    required this.serverUrl,
    required this.username,
    required this.token,
    this.refreshToken,
    this.lastSyncMs,
    this.mustChangePassword = false,
    this.email,
    this.emailVerified = false,
  });

  final String serverUrl;
  final String username;
  final String token;
  final String? refreshToken;
  final int? lastSyncMs;
  final bool mustChangePassword;
  final String? email;
  final bool emailVerified;

  SyncSession copyWith({
    String? serverUrl,
    String? username,
    String? token,
    String? refreshToken,
    int? lastSyncMs,
    bool? mustChangePassword,
    String? email,
    bool? emailVerified,
  }) => SyncSession(
    serverUrl: serverUrl ?? this.serverUrl,
    username: username ?? this.username,
    token: token ?? this.token,
    refreshToken: refreshToken ?? this.refreshToken,
    lastSyncMs: lastSyncMs ?? this.lastSyncMs,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    email: email ?? this.email,
    emailVerified: emailVerified ?? this.emailVerified,
  );

  Map<String, dynamic> toJson() => {
    'server_url': serverUrl,
    'username': username,
    'token': token,
    if (refreshToken != null && refreshToken!.isNotEmpty)
      'refresh_token': refreshToken,
    'last_sync_ms': lastSyncMs,
    'must_change_password': mustChangePassword,
    if (email != null && email!.isNotEmpty) 'email': email,
    'email_verified': emailVerified,
  };

  factory SyncSession.fromJson(Map<String, dynamic> json) => SyncSession(
    serverUrl: json['server_url'] as String,
    username: json['username'] as String,
    token: json['token'] as String,
    refreshToken: (json['refresh_token'] as String?)?.trim(),
    lastSyncMs: (json['last_sync_ms'] as num?)?.toInt(),
    mustChangePassword: json['must_change_password'] == true,
    email: (json['email'] as String?)?.trim(),
    emailVerified: json.containsKey('email_verified')
        ? json['email_verified'] == true
        : true,
  );
}

class SyncException implements Exception {
  const SyncException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

class SharedDeckSummary {
  const SharedDeckSummary({
    required this.code,
    required this.ownerUsername,
    required this.deckName,
    required this.format,
    required this.cardCount,
    required this.createdAt,
  });

  final String code;
  final String ownerUsername;
  final String deckName;
  final String format;
  final int cardCount;
  final int createdAt;

  factory SharedDeckSummary.fromJson(Map<String, dynamic> json) =>
      SharedDeckSummary(
        code: json['code'] as String? ?? '',
        ownerUsername: json['owner_username'] as String? ?? '',
        deckName: json['deck_name'] as String? ?? 'Deck',
        format: json['format'] as String? ?? 'Commander',
        cardCount: (json['card_count'] as num?)?.toInt() ?? 0,
        createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
      );
}

class MatchRoomSnapshot {
  const MatchRoomSnapshot({
    required this.code,
    required this.state,
    required this.version,
    this.updatedBy,
  });

  final String code;
  final Map<String, dynamic> state;
  final int version;
  final String? updatedBy;

  factory MatchRoomSnapshot.fromJson(Map<String, dynamic> json) =>
      MatchRoomSnapshot(
        code: json['code'] as String? ?? '',
        state: (json['state'] as Map?)?.cast<String, dynamic>() ?? const {},
        version: (json['version'] as num?)?.toInt() ?? 1,
        updatedBy: json['updated_by'] as String?,
      );
}

class ServerHealthStatus {
  const ServerHealthStatus({
    required this.ok,
    required this.protocolVersion,
    required this.features,
  });

  final bool ok;
  final int protocolVersion;
  final List<String> features;

  bool get isCompatible =>
      ok &&
      protocolVersion >= SyncClient.requiredProtocolVersion &&
      SyncClient.requiredFeatures.every(features.contains);

  List<String> get missingFeatures => [
    for (final f in SyncClient.requiredFeatures)
      if (!features.contains(f)) f,
  ];
}

class SyncSummary {
  const SyncSummary({
    required this.decks,
    required this.matches,
    required this.collections,
    required this.cards,
  });

  final int decks;
  final int matches;
  final int collections;
  final int cards;
}

class ArchidektIntegrationStatus {
  const ArchidektIntegrationStatus({
    required this.connected,
    this.archidektUsername,
  });

  final bool connected;
  final String? archidektUsername;

  factory ArchidektIntegrationStatus.fromJson(Map<String, dynamic> json) =>
      ArchidektIntegrationStatus(
        connected: json['connected'] == true,
        archidektUsername: (json['archidekt_username'] as String?)?.trim(),
      );
}

class _AutoSyncState {
  Future<SyncSummary?>? inFlight;
  Future<void> queueTail = Future.value();
  DateTime? lastCompletedAt;
}

class SyncClient {
  SyncClient({required this.store, http.Client? client})
    : _client = client ?? http.Client();

  static final Expando<_AutoSyncState> _autoSyncStates =
      Expando<_AutoSyncState>();

  static _AutoSyncState _autoSyncStateFor(CollectionStore store) {
    var state = _autoSyncStates[store];
    if (state == null) {
      state = _AutoSyncState();
      _autoSyncStates[store] = state;
    }
    return state;
  }

  static const localLanServerUrl = 'http://192.168.15.4:8090';
  static const externalTunnelServerUrl =
      'https://skity-midia.tail04bcb5.ts.net:8443';
  static const _lanFailoverTimeout = Duration(milliseconds: 1200);

  /// Retorna a URL oficial alternativa para failover automático (`LAN ↔ Túnel`),
  /// ou `null` para URLs customizadas/locais de teste.
  static String? alternateOfficialServerUrl(String baseUrl) {
    final normalized = _normalizeStatic(baseUrl);
    if (normalized == localLanServerUrl) return externalTunnelServerUrl;
    if (normalized == externalTunnelServerUrl) return localLanServerUrl;
    return null;
  }

  static bool _isTransportError(Object error) {
    if (error is TimeoutException || error is http.ClientException) {
      return true;
    }
    final typeName = error.runtimeType.toString();
    return typeName.contains('SocketException') ||
        typeName.contains('HandshakeException') ||
        typeName.contains('TlsException');
  }

  Future<({http.Response response, String resolvedBase})> _sendWithFailover(
    String serverUrl,
    Future<http.Response> Function(String base, Duration timeout) send, {
    required Duration defaultTimeout,
  }) async {
    final primary = _normalizeBase(serverUrl);
    final rawFallback = alternateOfficialServerUrl(primary);
    // Never downgrade an HTTPS connection to a non-LAN HTTP host,
    // and on HTTPS Web pages (e.g. GitHub Pages), never fall back to any HTTP URL
    // because browsers block it as Mixed Content.
    final blockWebMixedFallback =
        kIsWeb &&
        Uri.base.scheme == 'https' &&
        rawFallback != null &&
        rawFallback.startsWith('http://');
    final fallback = (rawFallback != null &&
            (blockWebMixedFallback ||
                (primary.startsWith('https://') &&
                    rawFallback.startsWith('http://') &&
                    !isPrivateLanUrl(rawFallback))))
        ? null
        : rawFallback;
    // On HTTPS Web pages (e.g. GitHub Pages), browsers block plain HTTP LAN requests
    // as mixed content. Jump straight to the HTTPS tunnel fallback when available.
    if (kIsWeb &&
        Uri.base.scheme == 'https' &&
        primary.startsWith('http://') &&
        fallback != null &&
        fallback.startsWith('https://')) {
      final response = await send(fallback, defaultTimeout);
      return (response: response, resolvedBase: fallback);
    }
    final primaryTimeout = (fallback != null && primary == localLanServerUrl)
        ? (_lanFailoverTimeout < defaultTimeout
              ? _lanFailoverTimeout
              : defaultTimeout)
        : defaultTimeout;
    try {
      final response = await send(primary, primaryTimeout);
      return (response: response, resolvedBase: primary);
    } catch (error) {
      if (fallback == null || !_isTransportError(error)) rethrow;
      final response = await send(fallback, defaultTimeout);
      return (response: response, resolvedBase: fallback);
    }
  }

  static String get defaultServerUrl {
    if (kIsWeb) {
      final host = Uri.base.host.toLowerCase();
      if (host.isNotEmpty &&
          host != '192.168.15.4' &&
          host != 'localhost' &&
          host != '127.0.0.1') {
        return externalTunnelServerUrl;
      }
    }
    return localLanServerUrl;
  }

  static const requiredProtocolVersion = 2;
  static const requiredFeatures = [
    'sync',
    'sync_collection',
    'share_decks',
    'match_rooms',
  ];
  static const sessionCacheKey = 'mtg-local:sync_session';
  static const _sessionKey = sessionCacheKey;
  final CollectionStore store;
  final http.Client _client;

  Future<ServerHealthStatus> checkServerHealth(String serverUrl) async {
    final res = await _sendWithFailover(
      serverUrl,
      (base, timeout) => _client.get(Uri.parse('$base/health')).timeout(timeout),
      defaultTimeout: const Duration(seconds: 8),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Servidor Sync indisponível (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final features = (body['features'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    return ServerHealthStatus(
      ok: body['ok'] == true,
      protocolVersion: (body['protocol_version'] as num?)?.toInt() ?? 1,
      features: features,
    );
  }

  static const _sessionEnvelopeKeySeed = 'mtg-vault:session-at-rest:v1';

  static List<int> _deriveSessionKeystream(List<int> nonce, int length) {
    final secret = utf8.encode(_sessionEnvelopeKeySeed);
    final out = <int>[];
    var counter = 0;
    while (out.length < length) {
      final hmac = Hmac(sha256, secret);
      final block = hmac.convert([
        ...nonce,
        (counter >> 24) & 0xff,
        (counter >> 16) & 0xff,
        (counter >> 8) & 0xff,
        counter & 0xff,
      ]).bytes;
      out.addAll(block);
      counter++;
    }
    return out.sublist(0, length);
  }

  static String _sealSessionJson(String plainJson) {
    final rnd = Random.secure();
    final nonce = List<int>.generate(16, (_) => rnd.nextInt(256));
    final plainBytes = utf8.encode(plainJson);
    final stream = _deriveSessionKeystream(nonce, plainBytes.length);
    final cipher = List<int>.generate(
      plainBytes.length,
      (i) => plainBytes[i] ^ stream[i],
    );
    final mac = Hmac(
      sha256,
      utf8.encode(_sessionEnvelopeKeySeed),
    ).convert([...nonce, ...cipher]).bytes;
    return jsonEncode({
      'v': 1,
      'n': base64UrlEncode(nonce),
      'c': base64UrlEncode(cipher),
      'm': base64UrlEncode(mac),
    });
  }

  static String? _unsealSessionJson(Map<String, dynamic> envelope) {
    try {
      final nonce = base64Url.decode(envelope['n'] as String);
      final cipher = base64Url.decode(envelope['c'] as String);
      final mac = base64Url.decode(envelope['m'] as String);
      final expected = Hmac(
        sha256,
        utf8.encode(_sessionEnvelopeKeySeed),
      ).convert([...nonce, ...cipher]).bytes;
      if (mac.length != expected.length) return null;
      var diff = 0;
      for (var i = 0; i < mac.length; i++) {
        diff |= mac[i] ^ expected[i];
      }
      if (diff != 0) return null;
      final stream = _deriveSessionKeystream(nonce, cipher.length);
      final plain = List<int>.generate(
        cipher.length,
        (i) => cipher[i] ^ stream[i],
      );
      return utf8.decode(plain);
    } catch (_) {
      return null;
    }
  }

  static SyncSession? parseSessionEntry(CacheEntry? entry) {
    if (entry == null || entry.body.isEmpty) return null;
    try {
      final decoded = jsonDecode(entry.body);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['v'] == 1 && decoded.containsKey('c')) {
        final unsealed = _unsealSessionJson(decoded);
        if (unsealed == null) return null;
        return SyncSession.fromJson(
          jsonDecode(unsealed) as Map<String, dynamic>,
        );
      }
      return SyncSession.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  Future<SyncSession?> loadSession() async {
    final entry = await store.readCache(_sessionKey);
    return parseSessionEntry(entry);
  }

  Future<void> _saveSession(SyncSession session) => store.writeCache(
    _sessionKey,
    CacheEntry(
      _sealSessionJson(jsonEncode(session.toJson())),
      DateTime.utc(2099),
    ),
  );

  Future<SyncSession> switchSessionServerUrl(
    SyncSession session,
    String serverUrl,
  ) async {
    final updated = session.copyWith(serverUrl: _normalizeBase(serverUrl));
    await _saveSession(updated);
    return updated;
  }

  Future<void> logout() async {
    final current = await loadSession();
    if (current != null && current.token.trim().isNotEmpty) {
      try {
        await _sendWithFailover(
          current.serverUrl,
          (base, timeout) => _client
              .post(
                Uri.parse('$base/auth/logout'),
                headers: {
                  'Content-Type': 'application/json',
                  'Authorization': 'Bearer ${current.token}',
                },
                body: jsonEncode({
                  if (current.refreshToken != null &&
                      current.refreshToken!.isNotEmpty)
                    'refresh_token': current.refreshToken,
                }),
              )
              .timeout(timeout),
          defaultTimeout: const Duration(seconds: 5),
        );
      } catch (_) {}
    }
    await store.writeCache(_sessionKey, CacheEntry('', DateTime.utc(2099)));
  }

  Future<SyncSession?> refreshSession(SyncSession session) async {
    final rt = session.refreshToken?.trim() ?? '';
    if (rt.isEmpty) return null;
    final res = await _sendWithFailover(
      session.serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': rt}),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 10),
    );
    final response = res.response;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }
    final body = _decodeMap(response.body);
    final nextToken = (body['token'] as String?)?.trim() ?? '';
    if (nextToken.isEmpty) return null;
    final nextRefresh = (body['refresh_token'] as String?)?.trim();
    final nextEmail = (body['email'] as String?)?.trim();
    final updated = session.copyWith(
      serverUrl: res.resolvedBase,
      token: nextToken,
      refreshToken: (nextRefresh != null && nextRefresh.isNotEmpty)
          ? nextRefresh
          : session.refreshToken,
      email: (nextEmail != null && nextEmail.isNotEmpty)
          ? nextEmail
          : session.email,
      emailVerified: body.containsKey('email_verified')
          ? body['email_verified'] == true
          : session.emailVerified,
    );
    await _saveSession(updated);
    return updated;
  }

  Future<SyncSession> login({
    required String serverUrl,
    required String username,
    required String password,
  }) => _authenticate(
    endpoint: '/auth/login',
    serverUrl: serverUrl,
    username: username,
    password: password,
  );

  Future<SyncSession> register({
    required String serverUrl,
    required String username,
    required String password,
  }) => _authenticate(
    endpoint: '/auth/register',
    serverUrl: serverUrl,
    username: username,
    password: password,
  );

  Future<SyncSession> _authenticate({
    required String endpoint,
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final res = await _sendWithFailover(
      serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base$endpoint'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'username': username.trim(),
              'password': password,
            }),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 12),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ?? 'Falha na autenticação (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final session = SyncSession(
      serverUrl: res.resolvedBase,
      username: body['username'] as String? ?? username.trim(),
      token: body['token'] as String,
      refreshToken: (body['refresh_token'] as String?)?.trim(),
      mustChangePassword: body['must_change_password'] == true,
      email: (body['email'] as String?)?.trim(),
      emailVerified: body.containsKey('email_verified')
          ? body['email_verified'] == true
          : true,
    );
    await _saveSession(session);
    return session;
  }

  Future<SyncSession> changePassword(
    SyncSession session, {
    required String currentPassword,
    required String newPassword,
  }) async {
    final res = await _sendWithFailover(
      session.serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/password'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode({
              'current_password': currentPassword,
              'new_password': newPassword,
            }),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 12),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao alterar senha (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final nextToken = (body['token'] as String?)?.trim();
    final nextRefresh = (body['refresh_token'] as String?)?.trim();
    final updated = session.copyWith(
      serverUrl: res.resolvedBase,
      token: (nextToken != null && nextToken.isNotEmpty)
          ? nextToken
          : session.token,
      refreshToken: (nextRefresh != null && nextRefresh.isNotEmpty)
          ? nextRefresh
          : session.refreshToken,
      mustChangePassword: false,
    );
    await _saveSession(updated);
    return updated;
  }

  Future<void> requestEmailVerification(
    SyncSession session,
    String email,
  ) async {
    final res = await _sendWithFailover(
      session.serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/email/request-verification'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode({'email': email.trim()}),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 15),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao enviar código de verificação (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
  }

  Future<SyncSession> confirmEmailVerification(
    SyncSession session, {
    required String email,
    required String code,
  }) async {
    final res = await _sendWithFailover(
      session.serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/email/confirm'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode({
              'email': email.trim(),
              'code': code.trim(),
            }),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 12),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao confirmar e-mail (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final confirmedEmail = (body['email'] as String?)?.trim();
    final updated = session.copyWith(
      serverUrl: res.resolvedBase,
      email: (confirmedEmail != null && confirmedEmail.isNotEmpty)
          ? confirmedEmail
          : email.trim(),
      emailVerified: true,
    );
    await _saveSession(updated);
    return updated;
  }

  Future<String> forgotPassword({
    required String serverUrl,
    required String identifier,
  }) async {
    final res = await _sendWithFailover(
      serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/password/forgot'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'identifier': identifier.trim()}),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 15),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao solicitar recuperação de senha (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return body['message'] as String? ??
        'Se a conta existir e tiver um e-mail verificado, enviaremos um código de recuperação.';
  }

  Future<void> resetPassword({
    required String serverUrl,
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    final res = await _sendWithFailover(
      serverUrl,
      (base, timeout) => _client
          .post(
            Uri.parse('$base/auth/password/reset'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'identifier': identifier.trim(),
              'code': code.trim(),
              'new_password': newPassword,
            }),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 12),
    );
    final response = res.response;
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao redefinir senha (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
  }

  Future<int> pushDecks(SyncSession session) async {
    final summary = await pushAll(session);
    return summary.decks;
  }

  Future<SyncSummary> pushAll(SyncSession session) async {
    var activeBase = _normalizeBase(session.serverUrl);
    final snapshot = await store.exportDecksSnapshot();
    final decksStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .put(
            Uri.parse('$base/sync/decks'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode(snapshot),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 20),
    );
    activeBase = decksStep.resolvedBase;
    final response = decksStep.response;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = _decodeMap(response.body);
      throw SyncException(
        body['error'] as String? ?? 'Erro ao enviar decks (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final historySnapshot = await store.exportHistorySnapshot();
    final histStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .put(
            Uri.parse('$base/sync/history'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode(historySnapshot),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 20),
    );
    activeBase = histStep.resolvedBase;
    final histRes = histStep.response;
    if (histRes.statusCode < 200 || histRes.statusCode >= 300) {
      final body = _decodeMap(histRes.body);
      throw SyncException(
        body['error'] as String? ??
            'Erro ao enviar histórico (${histRes.statusCode}).',
        statusCode: histRes.statusCode,
      );
    }
    final collectionSnapshot = await store.exportCollectionSnapshot();
    final colStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .put(
            Uri.parse('$base/sync/collection'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode(collectionSnapshot),
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 30),
    );
    activeBase = colStep.resolvedBase;
    final colRes = colStep.response;
    if (colRes.statusCode < 200 || colRes.statusCode >= 300) {
      final body = _decodeMap(colRes.body);
      final serverErr = body['error'] as String?;
      if (colRes.statusCode == 404 && serverErr == 'Rota não encontrada.') {
        throw const SyncException(
          'O servidor Sync ainda não suporta sincronia de coleção/pastas. Atualize o server.py no CasaOS.',
          statusCode: 404,
        );
      }
      throw SyncException(
        serverErr ?? 'Erro ao enviar coleção (${colRes.statusCode}).',
        statusCode: colRes.statusCode,
      );
    }
    await _saveSession(
      session.copyWith(
        serverUrl: activeBase,
        lastSyncMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      ),
    );
    return SyncSummary(
      decks: (snapshot['decks'] as List).length,
      matches: (historySnapshot['matches'] as List).length,
      collections: (collectionSnapshot['collections'] as List).length,
      cards: (collectionSnapshot['cards'] as List).length,
    );
  }

  Future<int> pullDecks(SyncSession session) async {
    final summary = await pullAll(session);
    return summary.decks;
  }

  Future<SyncSummary> pullAll(SyncSession session) async {
    var activeBase = _normalizeBase(session.serverUrl);
    final decksStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .get(
            Uri.parse('$base/sync/decks'),
            headers: {'Authorization': 'Bearer ${session.token}'},
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 20),
    );
    activeBase = decksStep.resolvedBase;
    final response = decksStep.response;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = _decodeMap(response.body);
      throw SyncException(
        body['error'] as String? ?? 'Erro ao baixar decks (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    final snapshot = _decodeMap(response.body);
    final deckCount = await store.importDecksSnapshot(snapshot);

    var matchCount = 0;
    final histStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .get(
            Uri.parse('$base/sync/history'),
            headers: {'Authorization': 'Bearer ${session.token}'},
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 20),
    );
    activeBase = histStep.resolvedBase;
    final histRes = histStep.response;
    if (histRes.statusCode >= 200 && histRes.statusCode < 300) {
      matchCount = await store.importHistorySnapshot(_decodeMap(histRes.body));
    } else {
      final body = _decodeMap(histRes.body);
      final serverErr = body['error'] as String?;
      if (!(histRes.statusCode == 404 && serverErr == null)) {
        throw SyncException(
          serverErr ?? 'Erro ao baixar histórico (${histRes.statusCode}).',
          statusCode: histRes.statusCode,
        );
      }
    }

    var collectionCount = 0;
    var cardCount = 0;
    final colStep = await _sendWithFailover(
      activeBase,
      (base, timeout) => _client
          .get(
            Uri.parse('$base/sync/collection'),
            headers: {'Authorization': 'Bearer ${session.token}'},
          )
          .timeout(timeout),
      defaultTimeout: const Duration(seconds: 30),
    );
    activeBase = colStep.resolvedBase;
    final colRes = colStep.response;
    if (colRes.statusCode >= 200 && colRes.statusCode < 300) {
      final colBody = _decodeMap(colRes.body);
      collectionCount = (colBody['collections'] as List? ?? const []).length;
      cardCount = await store.importCollectionSnapshot(colBody);
    } else {
      final body = _decodeMap(colRes.body);
      final serverErr = body['error'] as String?;
      if (colRes.statusCode == 404 && serverErr == 'Rota não encontrada.') {
        throw const SyncException(
          'O servidor Sync ainda não suporta sincronia de coleção/pastas. Atualize o server.py no CasaOS.',
          statusCode: 404,
        );
      }
      throw SyncException(
        serverErr ?? 'Erro ao baixar coleção (${colRes.statusCode}).',
        statusCode: colRes.statusCode,
      );
    }

    await _saveSession(
      session.copyWith(
        serverUrl: activeBase,
        lastSyncMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      ),
    );
    return SyncSummary(
      decks: deckCount,
      matches: matchCount,
      collections: collectionCount,
      cards: cardCount,
    );
  }

  /// Sincroniza silenciosamente em segundo plano caso haja sessão válida.
  /// Nunca lança exceções; retorna `null` se não houver sessão, precisar
  /// trocar senha, estiver em cooldown ou se a rede/servidor falhar.
  Future<SyncSummary?> tryAutoSync({
    bool force = false,
    Duration? cooldown,
  }) {
    final state = _autoSyncStateFor(store);
    if (!force && state.inFlight != null) {
      return state.inFlight!;
    }
    if (!force &&
        cooldown != null &&
        state.lastCompletedAt != null &&
        DateTime.now().toUtc().difference(state.lastCompletedAt!) < cooldown) {
      return Future.value(null);
    }

    final prev = state.queueTail;
    final gate = Completer<void>();
    state.queueTail = gate.future;

    Future<SyncSummary?> run() async {
      try {
        await prev;
        final session = await loadSession();
        if (session == null ||
            session.mustChangePassword ||
            session.token.trim().isEmpty ||
            session.serverUrl.trim().isEmpty) {
          return null;
        }
        await pullAll(session);
        final postPullSession = await loadSession() ?? session;
        final pushed = await pushAll(postPullSession);
        final activeSession = await loadSession() ?? postPullSession;
        try {
          final tradeClient = TradeClient(store: store, client: _client);
          await tradeClient.syncOrFetchMyBinder(activeSession);
        } catch (_) {}
        state.lastCompletedAt = DateTime.now().toUtc();
        return pushed;
      } catch (_) {
        return null;
      } finally {
        if (!gate.isCompleted) gate.complete();
      }
    }

    final future = run();
    state.inFlight = future;
    future.whenComplete(() {
      if (identical(state.inFlight, future)) {
        state.inFlight = null;
      }
    });
    return future;
  }

  Future<String> shareDeck(
    SyncSession session,
    Map<String, dynamic> deckJson,
  ) async {
    final response = await _client
        .post(
          Uri.parse('${session.serverUrl}/share/decks'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode({'deck': deckJson}),
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao compartilhar deck (${response.statusCode}).',
      );
    }
    return body['code'] as String? ?? '';
  }

  Future<List<SharedDeckSummary>> listSharedDecks(String serverUrl) async {
    final base = _normalizeBase(serverUrl);
    final response = await _client
        .get(Uri.parse('$base/share/decks'))
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao listar decks compartilhados (${response.statusCode}).',
      );
    }
    final list = body['decks'] as List? ?? const [];
    return list
        .whereType<Map>()
        .map((m) => SharedDeckSummary.fromJson(m.cast<String, dynamic>()))
        .toList();
  }

  Future<Map<String, dynamic>> fetchSharedDeckByCode(
    String serverUrl,
    String code,
  ) async {
    final base = _normalizeBase(serverUrl);
    final cleanCode = code.trim().toUpperCase();
    final response = await _client
        .get(Uri.parse('$base/share/decks/$cleanCode'))
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Lista compartilhada não encontrada (${response.statusCode}).',
      );
    }
    return (body['deck'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Map<String, String> _roomHeaders({
    SyncSession? session,
    String? roomToken,
    bool jsonBody = false,
    String? accept,
  }) {
    final headers = <String, String>{};
    if (jsonBody) {
      headers['Content-Type'] = 'application/json';
    }
    if (accept != null) {
      headers['Accept'] = accept;
    }
    if (session != null) {
      headers['Authorization'] = 'Bearer ${session.token}';
    }
    final cleanToken = roomToken?.trim();
    if (cleanToken != null && cleanToken.isNotEmpty) {
      headers['X-Room-Token'] = cleanToken;
    }
    return headers;
  }

  Future<MatchRoomSnapshot> createMatchRoom(
    String serverUrl,
    Map<String, dynamic> state, {
    SyncSession? session,
    String? roomToken,
  }) async {
    final base = _normalizeBase(serverUrl);
    final response = await _client
        .post(
          Uri.parse('$base/rooms'),
          headers: _roomHeaders(
            session: session,
            roomToken: roomToken,
            jsonBody: true,
          ),
          body: jsonEncode({
            'state': state,
            'username': session?.username ?? 'Host',
          }),
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final serverErr = body['error'] as String?;
      if (response.statusCode == 404 && serverErr == 'Rota não encontrada.' ||
          response.statusCode == 400 &&
              (serverErr?.contains('Usuário e senha') ?? false)) {
        throw SyncException(
          'O servidor Sync em execução ainda não tem suporte a salas ao vivo. Atualize o arquivo server.py no CasaOS e reinicie o container.',
          statusCode: response.statusCode,
        );
      }
      throw SyncException(
        serverErr ?? 'Erro ao criar sala (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return MatchRoomSnapshot.fromJson(body);
  }

  Future<MatchRoomSnapshot> fetchMatchRoom(
    String serverUrl,
    String code, {
    String? roomToken,
  }) async {
    final base = _normalizeBase(serverUrl);
    final cleanCode = code.trim().toUpperCase();
    final response = await _client
        .get(
          Uri.parse('$base/rooms/$cleanCode'),
          headers: _roomHeaders(roomToken: roomToken),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final serverErr = body['error'] as String?;
      if (response.statusCode == 404 && serverErr == 'Rota não encontrada.') {
        throw const SyncException(
          'O servidor Sync em execução ainda não tem suporte a salas ao vivo. Atualize o arquivo server.py no CasaOS e reinicie o container.',
          statusCode: 404,
        );
      }
      throw SyncException(
        serverErr ?? 'Sala não encontrada (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return MatchRoomSnapshot.fromJson(body);
  }

  Future<MatchRoomSnapshot> updateMatchRoom(
    String serverUrl,
    String code,
    Map<String, dynamic> state, {
    SyncSession? session,
    String? roomToken,
  }) async {
    final base = _normalizeBase(serverUrl);
    final cleanCode = code.trim().toUpperCase();
    final response = await _client
        .put(
          Uri.parse('$base/rooms/$cleanCode'),
          headers: _roomHeaders(
            session: session,
            roomToken: roomToken,
            jsonBody: true,
          ),
          body: jsonEncode({
            'state': state,
            'username': session?.username ?? 'Jogador',
          }),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final serverErr = body['error'] as String?;
      if (response.statusCode == 404 && serverErr == 'Rota não encontrada.') {
        throw const SyncException(
          'O servidor Sync em execução ainda não tem suporte a salas ao vivo. Atualize o arquivo server.py no CasaOS e reinicie o container.',
          statusCode: 404,
        );
      }
      throw SyncException(
        serverErr ?? 'Erro ao atualizar sala (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return MatchRoomSnapshot.fromJson(body);
  }

  Future<MatchRoomSnapshot> patchMatchRoom(
    String serverUrl,
    String code,
    Map<String, dynamic> patch, {
    SyncSession? session,
    String? roomToken,
  }) async {
    final base = _normalizeBase(serverUrl);
    final cleanCode = code.trim().toUpperCase();
    final payload = <String, dynamic>{
      ...patch,
      if (!patch.containsKey('username'))
        'username': session?.username ?? 'Jogador',
    };
    final response = await _client
        .patch(
          Uri.parse('$base/rooms/$cleanCode'),
          headers: _roomHeaders(
            session: session,
            roomToken: roomToken,
            jsonBody: true,
          ),
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final serverErr = body['error'] as String?;
      if (response.statusCode == 404 && serverErr == 'Rota não encontrada.') {
        throw const SyncException(
          'O servidor Sync em execução ainda não suporta atualização parcial (PATCH). Atualize o arquivo server.py no CasaOS.',
          statusCode: 404,
        );
      }
      throw SyncException(
        serverErr ?? 'Erro ao atualizar sala (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return MatchRoomSnapshot.fromJson(body);
  }

  Stream<MatchRoomSnapshot> subscribeMatchRoomEvents(
    String serverUrl,
    String code, {
    String? roomToken,
  }) {
    final base = _normalizeBase(serverUrl);
    final cleanCode = code.trim().toUpperCase();
    late final StreamController<MatchRoomSnapshot> controller;
    StreamSubscription<String>? lineSub;
    var cancelled = false;

    Future<void> start() async {
      try {
        final request = http.Request(
          'GET',
          Uri.parse('$base/rooms/$cleanCode/events'),
        );
        request.headers.addAll(
          _roomHeaders(
            roomToken: roomToken,
            accept: 'text/event-stream',
          ),
        );
        final response = await _client
            .send(request)
            .timeout(const Duration(seconds: 10));
        if (cancelled) {
          final sub = response.stream.listen((_) {});
          unawaited(sub.cancel());
          return;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final rawErr = await response.stream
              .bytesToString()
              .catchError((_) => '');
          final body = _decodeMap(rawErr);
          final serverErr = body['error'] as String?;
          if (!controller.isClosed) {
            controller.addError(
              SyncException(
                serverErr ??
                    'Erro no stream em tempo real (${response.statusCode}).',
                statusCode: response.statusCode,
              ),
            );
            await controller.close();
          }
          return;
        }

        String? currentEvent;
        final dataLines = <String>[];

        void dispatchEvent() {
          if (dataLines.isEmpty) {
            currentEvent = null;
            return;
          }
          final rawData = dataLines.join('\n');
          final eventName = currentEvent;
          currentEvent = null;
          dataLines.clear();
          if (eventName != null &&
              eventName != 'state' &&
              eventName != 'message') {
            return;
          }
          final decoded = _decodeMap(rawData);
          if (decoded.isEmpty || !decoded.containsKey('state')) return;
          if (!cancelled && !controller.isClosed) {
            controller.add(MatchRoomSnapshot.fromJson(decoded));
          }
        }

        lineSub = response.stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .transform(const LineSplitter())
            .listen(
              (line) {
                if (cancelled || controller.isClosed) return;
                if (line.isEmpty) {
                  dispatchEvent();
                  return;
                }
                if (line.startsWith(':')) return;
                if (line.startsWith('event:')) {
                  currentEvent = line.substring(6).trim();
                } else if (line.startsWith('data:')) {
                  var value = line.substring(5);
                  if (value.startsWith(' ')) {
                    value = value.substring(1);
                  }
                  dataLines.add(value);
                }
              },
              onError: (Object err, StackTrace st) {
                if (!cancelled && !controller.isClosed) {
                  controller.addError(err, st);
                }
              },
              onDone: () {
                if (!cancelled && !controller.isClosed) {
                  dispatchEvent();
                  unawaited(controller.close());
                }
              },
              cancelOnError: false,
            );
      } catch (err, st) {
        if (!cancelled && !controller.isClosed) {
          controller.addError(err, st);
          await controller.close();
        }
      }
    }

    controller = StreamController<MatchRoomSnapshot>(
      onListen: () {
        unawaited(start());
      },
      onCancel: () async {
        cancelled = true;
        await lineSub?.cancel();
      },
    );
    return controller.stream;
  }

  static bool isPrivateLanHost(String host) {
    final clean = host.trim().toLowerCase();
    if (clean == 'localhost' || clean == '127.0.0.1' || clean == '::1') {
      return true;
    }
    if (clean.startsWith('192.168.') || clean.startsWith('10.')) return true;
    final m172 = RegExp(r'^172\.(\d+)\.').firstMatch(clean);
    if (m172 != null) {
      final second = int.tryParse(m172.group(1)!) ?? -1;
      if (second >= 16 && second <= 31) return true;
    }
    return false;
  }

  static bool isPrivateLanUrl(String url) {
    final parsed = Uri.tryParse(url);
    return parsed != null && isPrivateLanHost(parsed.host);
  }

  static String _normalizeStatic(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return trimmed;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      final probe = Uri.tryParse('https://$trimmed');
      final scheme = (probe != null && isPrivateLanHost(probe.host))
          ? 'http'
          : 'https';
      return '$scheme://$trimmed';
    }
    return trimmed;
  }

  String _normalizeBase(String raw) => _normalizeStatic(raw);

  Future<ArchidektIntegrationStatus> getArchidektStatus(
    SyncSession session,
  ) async {
    final base = _normalizeBase(session.serverUrl);
    final response = await _client
        .get(
          Uri.parse('$base/integrations/archidekt/status'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao consultar integração Archidekt (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return ArchidektIntegrationStatus.fromJson(body);
  }

  Future<ArchidektIntegrationStatus> connectArchidekt(
    SyncSession session, {
    String? token,
    String? password,
    String? archidektUsername,
  }) async {
    final base = _normalizeBase(session.serverUrl);
    final cleanUser = archidektUsername?.trim();
    final cleanKey = token?.trim();
    final response = await _client
        .post(
          Uri.parse('$base/integrations/archidekt/connect'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode({
            if (cleanKey != null && cleanKey.isNotEmpty) ...{
              'access_key': cleanKey,
              'token': cleanKey,
            },
            if (password != null && password.isNotEmpty) 'password': password,
            if (cleanUser != null && cleanUser.isNotEmpty)
              'archidekt_username': cleanUser,
          }),
        )
        .timeout(const Duration(seconds: 15));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao conectar conta Archidekt (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return ArchidektIntegrationStatus.fromJson(body);
  }

  Future<void> disconnectArchidekt(SyncSession session) async {
    final base = _normalizeBase(session.serverUrl);
    final response = await _client
        .delete(
          Uri.parse('$base/integrations/archidekt/connect'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao desconectar conta Archidekt (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
  }

  Future<Map<String, dynamic>> pushArchidektDeck(
    SyncSession session, {
    required String remoteDeckId,
    required Map<String, dynamic> payload,
  }) async {
    final base = _normalizeBase(session.serverUrl);
    final cleanId = remoteDeckId.trim();
    final response = await _client
        .post(
          Uri.parse('$base/integrations/archidekt/decks/$cleanId/push'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 15));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Erro ao enviar deck ao Archidekt (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }
    return body;
  }

  Map<String, dynamic> _decodeMap(String raw) {
    if (raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }
}
