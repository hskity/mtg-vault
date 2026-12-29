import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../domain/card_print.dart';
import '../domain/collection_card.dart';
import '../domain/trade_models.dart';
import 'api_cache.dart';
import 'collection_store.dart';
import 'sync_client.dart';

class CollectionRemovalResult {
  const CollectionRemovalResult({
    required this.matched,
    required this.removedQuantity,
    required this.remainingQuantity,
    this.cardName,
  });

  final bool matched;
  final int removedQuantity;
  final int remainingQuantity;
  final String? cardName;
}

class TradeClient {
  TradeClient({required this.store, http.Client? client})
    : _client = client ?? http.Client();

  static const localBinderCacheKey = 'mtg-local:trade_binder';
  static const localBinderDirtyCacheKey = 'mtg-local:trade_binder_dirty';
  static const defaultPublicWebBase =
      'https://skity-midia.tail04bcb5.ts.net:8443/vault/';

  final CollectionStore store;
  final http.Client _client;

  static String _normalizeBase(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return SyncClient.defaultServerUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  static Map<String, dynamic> _decodeMap(String body) {
    if (body.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } catch (_) {
      return const {};
    }
  }

  /// Extrai `?trade=CODE` (e `&server=...` opcional) de uma URL aberta no navegador/app.
  static TradeLinkPayload? parseTradeUri(Uri uri) {
    final code = uri.queryParameters['trade']?.trim().toUpperCase() ?? '';
    if (code.isEmpty) return null;
    final server = uri.queryParameters['server']?.trim();
    return TradeLinkPayload(
      code: code,
      serverUrl: server == null || server.isEmpty ? null : server,
    );
  }

  /// Gera link compartilhável para a vitrine pública de trocas.
  static String buildShareUrl(String shareCode, {String? serverUrl}) {
    final code = shareCode.trim().toUpperCase();
    final Uri base;
    if (kIsWeb) {
      final current = Uri.base;
      base = Uri(
        scheme: current.scheme,
        userInfo: current.userInfo,
        host: current.host,
        port: current.hasPort ? current.port : null,
        path: current.path,
      );
    } else {
      base = Uri.parse(defaultPublicWebBase);
    }
    final params = <String, String>{'trade': code};
    final cleanServer = serverUrl?.trim() ?? '';
    if (cleanServer.isNotEmpty &&
        cleanServer != SyncClient.localLanServerUrl &&
        cleanServer != SyncClient.externalTunnelServerUrl) {
      params['server'] = cleanServer;
    }
    return base.replace(queryParameters: params).toString();
  }

  Future<TradeBinder> loadLocalBinder() async {
    try {
      final entry = await store.readCache(localBinderCacheKey);
      if (entry == null || entry.body.trim().isEmpty) {
        return const TradeBinder();
      }
      final decoded = jsonDecode(entry.body);
      if (decoded is Map<String, dynamic>) {
        return TradeBinder.fromJson(decoded);
      }
    } catch (_) {}
    return const TradeBinder();
  }

  Future<void> saveLocalBinder(TradeBinder binder) async {
    await store.writeCache(
      localBinderCacheKey,
      CacheEntry(jsonEncode(binder.toJson()), DateTime.utc(2099)),
    );
  }

  Future<bool> isLocalBinderDirty() async {
    try {
      final entry = await store.readCache(localBinderDirtyCacheKey);
      return entry?.body.trim() == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<void> setLocalBinderDirty(bool dirty) async {
    await store.writeCache(
      localBinderDirtyCacheKey,
      CacheEntry(dirty ? 'true' : '', DateTime.utc(2099)),
    );
  }

  Future<TradeBinder> fetchMyBinder(SyncSession session) async {
    final base = _normalizeBase(session.serverUrl);
    final resp = await _client
        .get(
          Uri.parse('$base/trades/me'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Falha ao carregar lista de troca (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    final remote = TradeBinder.fromJson(body);
    await saveLocalBinder(remote);
    await setLocalBinderDirty(false);
    return remote;
  }

  Future<TradeBinder> syncOrFetchMyBinder(SyncSession session) async {
    if (await isLocalBinderDirty()) {
      final local = await loadLocalBinder();
      return saveMyBinder(local, session: session);
    }
    return fetchMyBinder(session);
  }

  Future<TradeBinder> saveMyBinder(
    TradeBinder binder, {
    SyncSession? session,
    bool regenerateCode = false,
  }) async {
    final localUpdated = binder.copyWith(
      updatedAt: DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000,
    );
    await saveLocalBinder(localUpdated);
    if (session == null || session.token.trim().isEmpty) {
      await setLocalBinderDirty(true);
      return localUpdated;
    }

    final base = _normalizeBase(session.serverUrl);
    final payload = {
      'display_name': localUpdated.displayName.isEmpty
          ? session.username
          : localUpdated.displayName,
      'bio': localUpdated.bio,
      'have': localUpdated.have.map((e) => e.toJson()).toList(),
      'want': localUpdated.want.map((e) => e.toJson()).toList(),
      if (regenerateCode) 'regenerate_code': true,
    };
    try {
      final resp = await _client
          .put(
            Uri.parse('$base/trades/me'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.token}',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 12));
      final body = _decodeMap(resp.body);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        if (resp.statusCode >= 500) {
          await setLocalBinderDirty(true);
        }
        throw SyncException(
          body['error'] as String? ??
              'Falha ao salvar lista de troca (${resp.statusCode}).',
          statusCode: resp.statusCode,
        );
      }
      final synced = TradeBinder.fromJson(body);
      await saveLocalBinder(synced);
      await setLocalBinderDirty(false);
      return synced;
    } catch (err) {
      if (err is! SyncException) {
        await setLocalBinderDirty(true);
      }
      rethrow;
    }
  }

  /// Adiciona (ou soma quantidade de) uma carta da coleção na lista Have.
  Future<TradeBinder> addCollectionCardToHave(
    CollectionCard card, {
    int quantity = 1,
    String note = '',
    SyncSession? session,
  }) async {
    final current = await loadLocalBinder();
    final incoming = TradeItem.fromCollectionCard(
      card,
      quantity: quantity.clamp(1, card.quantity),
      note: note,
    );
    final nextHave = List<TradeItem>.from(current.have);
    final idx = nextHave.indexWhere(
      (item) =>
          (item.collectionCardId != null &&
              card.id != null &&
              item.collectionCardId == card.id) ||
          item.naturalKey == incoming.naturalKey,
    );
    if (idx >= 0) {
      final existing = nextHave[idx];
      final combinedQty = (existing.quantity + incoming.quantity).clamp(
        1,
        card.quantity,
      );
      nextHave[idx] = existing.copyWith(
        collectionCardId: card.id ?? existing.collectionCardId,
        quantity: combinedQty,
        unitPriceUsd: card.unitPriceUsd ?? existing.unitPriceUsd,
        baselinePriceUsd: existing.baselinePriceUsd ?? card.unitPriceUsd,
        imageUri: card.thumbnailUri ?? card.imageUri ?? existing.imageUri,
        note: note.trim().isNotEmpty ? note.trim() : existing.note,
      );
    } else {
      nextHave.add(incoming);
    }
    return saveMyBinder(current.copyWith(have: nextHave), session: session);
  }

  Future<TradeBinder> fetchPublicBinder(
    String shareCode, {
    String? serverUrl,
  }) async {
    final code = shareCode.trim().toUpperCase();
    if (code.isEmpty) {
      throw const SyncException('Informe um código de troca válido.');
    }
    final base = _normalizeBase(serverUrl ?? SyncClient.defaultServerUrl);
    final resp = await _client
        .get(Uri.parse('$base/trades/public/$code'))
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Lista de troca não encontrada (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    return TradeBinder.fromJson(body);
  }

  Future<TradeInterest> declareInterest({
    required String shareCode,
    required TradeListType listType,
    required String itemId,
    required String requesterName,
    int quantity = 1,
    String contact = '',
    String message = '',
    String? serverUrl,
    SyncSession? session,
  }) async {
    final cleanName = requesterName.trim();
    if (cleanName.isEmpty) {
      throw const SyncException('Informe seu nome para declarar interesse.');
    }
    final code = shareCode.trim().toUpperCase();
    final base = _normalizeBase(
      serverUrl ?? session?.serverUrl ?? SyncClient.defaultServerUrl,
    );
    final headers = <String, String>{'Content-Type': 'application/json'};
    if (session != null && session.token.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${session.token}';
    }
    final resp = await _client
        .post(
          Uri.parse('$base/trades/public/$code/interest'),
          headers: headers,
          body: jsonEncode({
            'list_type': listType.name,
            'item_id': itemId,
            'quantity': quantity.clamp(1, 999),
            'requester_name': cleanName,
            'contact': contact.trim(),
            'message': message.trim(),
          }),
        )
        .timeout(const Duration(seconds: 12));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Falha ao enviar interesse (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    final interestJson =
        (body['interest'] as Map?)?.cast<String, dynamic>() ?? const {};
    return TradeInterest.fromJson(interestJson);
  }

  Future<TradeInboxSnapshot> fetchInbox(SyncSession session) async {
    final base = _normalizeBase(session.serverUrl);
    final resp = await _client
        .get(
          Uri.parse('$base/trades/inbox'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Falha ao carregar central de trocas (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    final items = ((body['interests'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => TradeInterest.fromJson(m.cast<String, dynamic>()))
        .toList();
    final pending =
        (body['pending_count'] as num?)?.toInt() ??
        items.where((i) => i.isPending).length;
    final local = await loadLocalBinder();
    if (local.pendingCount != pending) {
      await saveLocalBinder(local.copyWith(pendingCount: pending));
    }
    return TradeInboxSnapshot(interests: items, pendingCount: pending);
  }

  Future<TradeInterest> resolveInterest(
    SyncSession session, {
    required int interestId,
    required TradeInterestStatus status,
    bool updateBinder = false,
  }) async {
    final base = _normalizeBase(session.serverUrl);
    final resp = await _client
        .patch(
          Uri.parse('$base/trades/inbox/$interestId'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer ${session.token}',
          },
          body: jsonEncode({
            'status': status.name,
            'update_binder': updateBinder,
          }),
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Falha ao atualizar solicitação (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    final interestJson =
        (body['interest'] as Map?)?.cast<String, dynamic>() ?? const {};
    return TradeInterest.fromJson(interestJson);
  }

  /// Remove (ou decrementa) da coleção local a carta correspondente a um interesse aceito.
  Future<CollectionRemovalResult> removeInterestCardFromCollection(
    TradeInterest interest,
  ) async {
    final target = interest.card;
    CollectionCard? match;
    if (target.collectionCardId != null) {
      match = await store.find(target.collectionCardId!);
    }
    if (match == null) {
      final allCards = await store.list();
      for (final candidate in allCards) {
        final sameScryfall =
            target.scryfallId.isNotEmpty &&
            candidate.scryfallId.toLowerCase() ==
                target.scryfallId.toLowerCase() &&
            candidate.finish == target.finish &&
            candidate.language.toLowerCase() == target.language.toLowerCase();
        final sameSetAndNumber =
            target.setCode.isNotEmpty &&
            target.collectorNumber.isNotEmpty &&
            candidate.setCode.toLowerCase() == target.setCode.toLowerCase() &&
            candidate.collectorNumber == target.collectorNumber &&
            candidate.finish == target.finish;
        final sameNameOnly =
            target.scryfallId.isEmpty &&
            target.setCode.isEmpty &&
            candidate.name.toLowerCase() == target.name.toLowerCase();
        if (sameScryfall || sameSetAndNumber || sameNameOnly) {
          match = candidate;
          break;
        }
      }
    }
    if (match == null || match.id == null) {
      return const CollectionRemovalResult(
        matched: false,
        removedQuantity: 0,
        remainingQuantity: 0,
      );
    }
    final toRemove = interest.quantity.clamp(1, match.quantity);
    final remaining = match.quantity - toRemove;
    await store.setQuantity(match.id!, remaining);
    return CollectionRemovalResult(
      matched: true,
      removedQuantity: toRemove,
      remainingQuantity: remaining,
      cardName: match.name,
    );
  }

  /// Consulta matches automáticos `Have × Want` com outros jogadores no servidor.
  Future<List<TradePartnerMatch>> fetchTradeMatches(SyncSession session) async {
    final base = _normalizeBase(session.serverUrl);
    final resp = await _client
        .get(
          Uri.parse('$base/trades/matches'),
          headers: {'Authorization': 'Bearer ${session.token}'},
        )
        .timeout(const Duration(seconds: 10));
    final body = _decodeMap(resp.body);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw SyncException(
        body['error'] as String? ??
            'Falha ao buscar matches de troca (${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    return ((body['matches'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => TradePartnerMatch.fromJson(m.cast<String, dynamic>()))
        .toList();
  }

  /// Propaga cotações atualizadas do Scryfall para os itens do fichário local,
  /// preservando `baselinePriceUsd` para detecção de Price Spikes.
  Future<int> propagateCollectionPrices(
    Map<String, CardPrint> printsByScryfallId, {
    SyncSession? session,
  }) async {
    final localBinder = await loadLocalBinder();
    if (localBinder.have.isEmpty && localBinder.want.isEmpty) return 0;

    final normalizedPrints = <String, CardPrint>{
      for (final entry in printsByScryfallId.entries)
        entry.key.trim().toLowerCase(): entry.value,
    };

    var updatedCount = 0;

    List<TradeItem> updateList(List<TradeItem> items) {
      return [
        for (final item in items)
          () {
            final key = item.scryfallId.trim().toLowerCase();
            final print = key.isEmpty ? null : normalizedPrints[key];
            if (print == null) return item;
            final newUsd =
                print.priceUsd(item.finish) ?? print.priceUsd(CardFinish.nonfoil);
            if (newUsd == null || !newUsd.isFinite || newUsd < 0) return item;
            final changed =
                item.unitPriceUsd == null ||
                (newUsd - item.unitPriceUsd!).abs() > 0.0001;
            if (!changed) return item;
            updatedCount++;
            return item.copyWith(
              unitPriceUsd: newUsd,
              baselinePriceUsd:
                  item.baselinePriceUsd ?? item.unitPriceUsd ?? newUsd,
            );
          }(),
      ];
    }

    final nextHave = updateList(localBinder.have);
    final nextWant = updateList(localBinder.want);
    if (updatedCount == 0) return 0;

    final updatedBinder = localBinder.copyWith(
      have: nextHave,
      want: nextWant,
    );
    try {
      await saveMyBinder(updatedBinder, session: session);
    } catch (_) {
      // saveMyBinder já persiste localmente e marca dirty se estiver offline.
    }
    return updatedCount;
  }
}
