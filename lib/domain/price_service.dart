import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../data/api_cache.dart';
import 'deck.dart';

/// Moeda preferida para exibição de preços estimados no app.
enum DisplayCurrency { usd, brl }

/// Cotação USD -> BRL em cache ou obtida via API pública.
class FxRateSnapshot {
  const FxRateSnapshot({
    required this.usdToBrl,
    required this.fetchedAt,
    this.isFallback = false,
  });

  final double usdToBrl;
  final DateTime fetchedAt;
  final bool isFallback;
}

/// Cotação manual/informada pelo usuário na LigaMagic para um deck.
class LigaMagicDeckQuote {
  const LigaMagicDeckQuote({
    required this.brlTotal,
    required this.updatedAt,
    this.note = '',
  });

  final double brlTotal;
  final DateTime updatedAt;
  final String note;
}

/// Serviço de preços (TCGplayer USD, conversão estimada para BRL e links LigaMagic).
class PriceService {
  const PriceService();

  static const double defaultUsdToBrl = 5.50;
  static const String fxCacheKey = 'mtg-local:fx:usd_brl';
  static const String brlMultiplierCacheKey = 'mtg-local:price:brl_multiplier';
  static const String displayCurrencyCacheKey = 'mtg-local:price:currency';

  static String ligaMagicQuoteKey(int deckId) =>
      'mtg-local:deck:$deckId:ligamagic_quote';

  static const Duration _fxCacheTtl = Duration(hours: 24);
  static const Duration _fxTimeout = Duration(seconds: 8);
  static final Uri _fxEndpoint = Uri.parse(
    'https://open.er-api.com/v6/latest/USD',
  );

  /// Carrega a taxa USD -> BRL do cache (< 24h) ou busca online com fallback seguro.
  static Future<FxRateSnapshot> loadUsdToBrlRate(
    ApiCache store, {
    http.Client? client,
    bool forceRefresh = false,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toUtc();
    CacheEntry? entry;
    try {
      entry = await store.readCache(fxCacheKey);
    } catch (_) {
      entry = null;
    }

    final cached = _decodeFxCache(entry);
    if (!forceRefresh &&
        cached != null &&
        entry != null &&
        current.difference(cached.fetchedAt) < _fxCacheTtl &&
        !current.isAfter(entry.expiresAt.toUtc())) {
      return cached;
    }

    final activeClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final response = await activeClient.get(_fxEndpoint).timeout(_fxTimeout);
      if (response.statusCode != 200) {
        throw StateError('HTTP ${response.statusCode}');
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        throw const FormatException('Resposta de câmbio inválida.');
      }
      final rates = decoded['rates'];
      if (rates is! Map) {
        throw const FormatException('Taxas de câmbio ausentes.');
      }
      final rawBrl = rates['BRL'];
      final rate = rawBrl is num
          ? rawBrl.toDouble()
          : double.tryParse(rawBrl?.toString() ?? '');
      if (rate == null || !rate.isFinite || rate <= 0) {
        throw const FormatException('Taxa BRL inválida.');
      }

      final fresh = FxRateSnapshot(
        usdToBrl: rate,
        fetchedAt: current,
        isFallback: false,
      );
      try {
        await store.writeCache(
          fxCacheKey,
          CacheEntry(
            jsonEncode({
              'usd_to_brl': fresh.usdToBrl,
              'fetched_at': fresh.fetchedAt.toUtc().millisecondsSinceEpoch,
            }),
            current.add(_fxCacheTtl),
          ),
        );
      } catch (_) {}
      return fresh;
    } catch (_) {
      if (cached != null) {
        return FxRateSnapshot(
          usdToBrl: cached.usdToBrl,
          fetchedAt: cached.fetchedAt,
          isFallback: true,
        );
      }
      return FxRateSnapshot(
        usdToBrl: defaultUsdToBrl,
        fetchedAt: current,
        isFallback: true,
      );
    } finally {
      if (ownsClient) {
        activeClient.close();
      }
    }
  }

  /// Lê apenas a cotação USD -> BRL salva em cache local, sem disparar requisições HTTP.
  static Future<FxRateSnapshot?> loadCachedUsdToBrlRate(ApiCache store) async {
    try {
      final entry = await store.readCache(fxCacheKey);
      return _decodeFxCache(entry);
    } catch (_) {
      return null;
    }
  }

  static FxRateSnapshot? _decodeFxCache(CacheEntry? entry) {
    if (entry == null || entry.body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(entry.body);
      if (decoded is! Map) return null;
      final rawRate = decoded['usd_to_brl'];
      final rate = rawRate is num
          ? rawRate.toDouble()
          : double.tryParse(rawRate?.toString() ?? '');
      if (rate == null || !rate.isFinite || rate <= 0) return null;

      final fetchedAt = _parseDateTime(
        decoded['fetched_at'],
        fallback: entry.expiresAt.toUtc().subtract(_fxCacheTtl),
      );
      return FxRateSnapshot(
        usdToBrl: rate,
        fetchedAt: fetchedAt,
        isFallback: false,
      );
    } catch (_) {
      return null;
    }
  }

  static DateTime _parseDateTime(Object? raw, {required DateTime fallback}) {
    if (raw is int) {
      return DateTime.fromMillisecondsSinceEpoch(raw, isUtc: true);
    }
    if (raw is num) {
      return DateTime.fromMillisecondsSinceEpoch(raw.toInt(), isUtc: true);
    }
    if (raw is String) {
      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed.toUtc();
    }
    return fallback.toUtc();
  }

  /// Carrega o multiplicador de ajuste para estimativa em BRL (padrão `1.0`, faixa `0.5..3.0`).
  static Future<double> loadBrlMultiplier(ApiCache store) async {
    CacheEntry? entry;
    try {
      entry = await store.readCache(brlMultiplierCacheKey);
    } catch (_) {
      return 1.0;
    }
    if (entry == null || entry.body.trim().isEmpty) return 1.0;
    try {
      final raw = entry.body.trim();
      final direct = double.tryParse(raw);
      if (direct != null) {
        return direct.isFinite ? direct.clamp(0.5, 3.0).toDouble() : 1.0;
      }
      final decoded = jsonDecode(raw);
      double? parsed;
      if (decoded is num) {
        parsed = decoded.toDouble();
      } else if (decoded is Map) {
        final value = decoded['multiplier'];
        parsed = value is num
            ? value.toDouble()
            : double.tryParse(value?.toString() ?? '');
      }
      if (parsed == null || !parsed.isFinite) return 1.0;
      return parsed.clamp(0.5, 3.0).toDouble();
    } catch (_) {
      return 1.0;
    }
  }

  /// Salva o multiplicador de ajuste BRL (limitado a `0.5..3.0`).
  static Future<void> saveBrlMultiplier(ApiCache store, double value) async {
    final clamped = value.isFinite ? value.clamp(0.5, 3.0).toDouble() : 1.0;
    await store.writeCache(
      brlMultiplierCacheKey,
      CacheEntry(jsonEncode({'multiplier': clamped}), DateTime.utc(2099)),
    );
  }

  /// Carrega a moeda preferida de exibição (`usd` por padrão).
  static Future<DisplayCurrency> loadDisplayCurrency(ApiCache store) async {
    CacheEntry? entry;
    try {
      entry = await store.readCache(displayCurrencyCacheKey);
    } catch (_) {
      return DisplayCurrency.usd;
    }
    final raw = entry?.body.trim().toLowerCase() ?? '';
    if (raw == 'brl') return DisplayCurrency.brl;
    return DisplayCurrency.usd;
  }

  /// Persiste a moeda preferida de exibição (`usd` ou `brl`).
  static Future<void> saveDisplayCurrency(
    ApiCache store,
    DisplayCurrency currency,
  ) async {
    await store.writeCache(
      displayCurrencyCacheKey,
      CacheEntry(currency.name, DateTime.utc(2099)),
    );
  }

  /// Carrega a cotação salva da LigaMagic para [deckId], se existir.
  static Future<LigaMagicDeckQuote?> loadLigaMagicQuote(
    ApiCache store,
    int deckId,
  ) async {
    CacheEntry? entry;
    try {
      entry = await store.readCache(ligaMagicQuoteKey(deckId));
    } catch (_) {
      return null;
    }
    if (entry == null || entry.body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(entry.body);
      if (decoded is! Map) return null;
      final rawTotal = decoded['brl_total'];
      final total = rawTotal is num
          ? rawTotal.toDouble()
          : double.tryParse(rawTotal?.toString() ?? '');
      if (total == null || !total.isFinite || total < 0) return null;
      final updatedAt = _parseDateTime(
        decoded['updated_at'],
        fallback: DateTime.now().toUtc(),
      );
      final note = decoded['note']?.toString() ?? '';
      return LigaMagicDeckQuote(
        brlTotal: total,
        updatedAt: updatedAt,
        note: note,
      );
    } catch (_) {
      return null;
    }
  }

  /// Salva uma cotação da LigaMagic para [deckId].
  static Future<void> saveLigaMagicQuote(
    ApiCache store,
    int deckId,
    LigaMagicDeckQuote quote,
  ) async {
    if (!quote.brlTotal.isFinite || quote.brlTotal < 0) {
      throw ArgumentError.value(quote.brlTotal, 'brlTotal', 'Valor inválido.');
    }
    await store.writeCache(
      ligaMagicQuoteKey(deckId),
      CacheEntry(
        jsonEncode({
          'brl_total': quote.brlTotal,
          'updated_at': quote.updatedAt.toUtc().millisecondsSinceEpoch,
          'note': quote.note.trim(),
        }),
        DateTime.utc(2099),
      ),
    );
  }

  /// Limpa a cotação da LigaMagic salva para [deckId].
  static Future<void> clearLigaMagicQuote(ApiCache store, int deckId) async {
    await store.writeCache(
      ligaMagicQuoteKey(deckId),
      CacheEntry('', DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)),
    );
  }

  static String formatUsd(double value) => 'US\$ ${value.toStringAsFixed(2)}';

  static String formatBrl(double value) =>
      'R\$ ${value.toStringAsFixed(2).replaceAll('.', ',')}';

  static double estimateBrl(
    double usd, {
    required double usdToBrl,
    double multiplier = 1.0,
  }) => usd * usdToBrl * multiplier;

  static String formatPrimaryPrice(
    double usd, {
    required DisplayCurrency currency,
    required double usdToBrl,
    double multiplier = 1.0,
  }) {
    if (currency == DisplayCurrency.brl) {
      return '≈ ${formatBrl(estimateBrl(usd, usdToBrl: usdToBrl, multiplier: multiplier))}';
    }
    return formatUsd(usd);
  }

  static String formatCardPriceSummary(
    double? usd, {
    required double usdToBrl,
    double multiplier = 1.0,
    DisplayCurrency currency = DisplayCurrency.usd,
  }) {
    if (usd == null || !usd.isFinite || usd < 0) {
      return 'Preço indisponível';
    }
    final brl = estimateBrl(usd, usdToBrl: usdToBrl, multiplier: multiplier);
    if (currency == DisplayCurrency.brl) {
      return '≈ ${formatBrl(brl)} · ${formatUsd(usd)} (TCGplayer)';
    }
    return '${formatUsd(usd)} (TCGplayer) · ≈ ${formatBrl(brl)}';
  }

  static String ligaMagicCardSearchUrl(String cardName) =>
      'https://www.ligamagic.com.br/?view=cards/card&card=${Uri.encodeQueryComponent(cardName.trim())}';

  static String ligaMagicDeckCreateUrl() =>
      'https://www.ligamagic.com.br/?view=dks/novo';

  /// Formata o deck (Comandante e Mainboard) em linhas `<qty> <name>` para colar na LigaMagic.
  static String formatLigaMagicDeckList(List<DeckCard> cards) {
    final ordered = <DeckCard>[
      ...cards.where((c) => c.zone == DeckZone.commander),
      ...cards.where((c) => c.zone == DeckZone.mainboard),
    ];
    final lines = <String>[];
    for (final card in ordered) {
      final name = card.name.trim();
      if (name.isEmpty || card.quantity <= 0) continue;
      lines.add('${card.quantity} $name');
    }
    return lines.join('\n');
  }

  /// Formata apenas as cartas faltantes do deck ativo (Comandante e Mainboard) no padrão LigaMagic.
  static String formatMissingLigaMagicDeckList(
    List<DeckCard> cards,
    Map<String, int> ownedByName,
  ) {
    final remainingOwned = <String, int>{};
    for (final entry in ownedByName.entries) {
      final key = entry.key.trim().toLowerCase();
      if (key.isEmpty || entry.value <= 0) continue;
      remainingOwned[key] = (remainingOwned[key] ?? 0) + entry.value;
    }

    final ordered = <DeckCard>[
      ...cards.where((c) => c.zone == DeckZone.commander),
      ...cards.where((c) => c.zone == DeckZone.mainboard),
    ];
    final lines = <String>[];
    for (final card in ordered) {
      final name = card.name.trim();
      if (name.isEmpty || card.quantity <= 0) continue;
      final key = name.toLowerCase();
      final available = remainingOwned[key] ?? 0;
      final used = math.min(card.quantity, math.max(0, available));
      remainingOwned[key] = math.max(0, available - used);
      final missing = math.max(0, card.quantity - used);
      if (missing > 0) {
        lines.add('$missing $name');
      }
    }
    return lines.join('\n');
  }
}
