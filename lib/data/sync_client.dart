import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_cache.dart';
import 'collection_store.dart';

class SyncSession {
  const SyncSession({
    required this.serverUrl,
    required this.username,
    required this.token,
    this.lastSyncMs,
  });

  final String serverUrl;
  final String username;
  final String token;
  final int? lastSyncMs;

  Map<String, dynamic> toJson() => {
    'server_url': serverUrl,
    'username': username,
    'token': token,
    'last_sync_ms': lastSyncMs,
  };

  factory SyncSession.fromJson(Map<String, dynamic> json) => SyncSession(
    serverUrl: json['server_url'] as String,
    username: json['username'] as String,
    token: json['token'] as String,
    lastSyncMs: (json['last_sync_ms'] as num?)?.toInt(),
  );
}

class SyncException implements Exception {
  const SyncException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SyncClient {
  SyncClient({required this.store, http.Client? client})
    : _client = client ?? http.Client();

  static const _sessionKey = 'mtg-local:sync_session';
  final CollectionStore store;
  final http.Client _client;

  Future<SyncSession?> loadSession() async {
    final entry = await store.readCache(_sessionKey);
    if (entry == null || entry.body.isEmpty) return null;
    try {
      return SyncSession.fromJson(
        jsonDecode(entry.body) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveSession(SyncSession session) => store.writeCache(
    _sessionKey,
    CacheEntry(
      jsonEncode(session.toJson()),
      DateTime.utc(2099),
    ),
  );

  Future<void> logout() => store.writeCache(
    _sessionKey,
    CacheEntry('', DateTime.utc(2099)),
  );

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
    final base = _normalizeBase(serverUrl);
    final response = await _client
        .post(
          Uri.parse('$base$endpoint'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'username': username.trim(),
            'password': password,
          }),
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ?? 'Falha na autenticação (${response.statusCode}).',
      );
    }
    final session = SyncSession(
      serverUrl: base,
      username: body['username'] as String? ?? username.trim(),
      token: body['token'] as String,
    );
    await _saveSession(session);
    return session;
  }

  Future<int> pushDecks(SyncSession session) async {
    final snapshot = await store.exportDecksSnapshot();
    final response = await _client
        .put(
          Uri.parse('${session.serverUrl}/sync/decks'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode(snapshot),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = _decodeMap(response.body);
      throw SyncException(
        body['error'] as String? ?? 'Erro ao enviar decks (${response.statusCode}).',
      );
    }
    final historySnapshot = await store.exportHistorySnapshot();
    await _client
        .put(
          Uri.parse('${session.serverUrl}/sync/history'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode(historySnapshot),
        )
        .timeout(const Duration(seconds: 20));
    await _saveSession(
      SyncSession(
        serverUrl: session.serverUrl,
        username: session.username,
        token: session.token,
        lastSyncMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      ),
    );
    return (snapshot['decks'] as List).length;
  }

  Future<int> pullDecks(SyncSession session) async {
    final response = await _client
        .get(
          Uri.parse('${session.serverUrl}/sync/decks'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final body = _decodeMap(response.body);
      throw SyncException(
        body['error'] as String? ?? 'Erro ao baixar decks (${response.statusCode}).',
      );
    }
    final snapshot = _decodeMap(response.body);
    final count = await store.importDecksSnapshot(snapshot);
    try {
      final histRes = await _client
          .get(
            Uri.parse('${session.serverUrl}/sync/history'),
            headers: {'Authorization': 'Bearer ${session.token}'},
          )
          .timeout(const Duration(seconds: 20));
      if (histRes.statusCode >= 200 && histRes.statusCode < 300) {
        await store.importHistorySnapshot(_decodeMap(histRes.body));
      }
    } catch (_) {}
    await _saveSession(
      SyncSession(
        serverUrl: session.serverUrl,
        username: session.username,
        token: session.token,
        lastSyncMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      ),
    );
    return count;
  }

  String _normalizeBase(String raw) {
    final trimmed = raw.trim().replaceAll(RegExp(r'/+$'), '');
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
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
