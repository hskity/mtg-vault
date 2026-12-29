import 'card_print.dart';
import 'collection_card.dart';

enum TradeListType { have, want }

enum TradeInterestStatus { pending, accepted, declined }

/// Um item na lista Have (Para Troca) ou Want (Procurando) de um perfil.
class TradeItem {
  const TradeItem({
    required this.id,
    this.collectionCardId,
    this.scryfallId = '',
    required this.name,
    this.setCode = '',
    this.setName = '',
    this.collectorNumber = '',
    this.language = 'en',
    this.finish = CardFinish.nonfoil,
    this.condition = CardCondition.unspecified,
    this.quantity = 1,
    this.unitPriceUsd,
    this.baselinePriceUsd,
    this.imageUri,
    this.note = '',
  });

  final String id;
  final int? collectionCardId;
  final String scryfallId;
  final String name;
  final String setCode;
  final String setName;
  final String collectorNumber;
  final String language;
  final CardFinish finish;
  final CardCondition condition;
  final int quantity;
  final double? unitPriceUsd;
  final double? baselinePriceUsd;
  final String? imageUri;
  final String note;

  double? get priceSpikeRatio {
    if (baselinePriceUsd == null ||
        baselinePriceUsd! <= 0 ||
        unitPriceUsd == null) {
      return null;
    }
    return (unitPriceUsd! - baselinePriceUsd!) / baselinePriceUsd!;
  }

  bool get hasPriceSpike => (priceSpikeRatio ?? 0) >= 0.25 - 1e-9;

  TradeItem copyWith({
    String? id,
    int? collectionCardId,
    String? scryfallId,
    String? name,
    String? setCode,
    String? setName,
    String? collectorNumber,
    String? language,
    CardFinish? finish,
    CardCondition? condition,
    int? quantity,
    double? unitPriceUsd,
    double? baselinePriceUsd,
    String? imageUri,
    String? note,
  }) => TradeItem(
    id: id ?? this.id,
    collectionCardId: collectionCardId ?? this.collectionCardId,
    scryfallId: scryfallId ?? this.scryfallId,
    name: name ?? this.name,
    setCode: setCode ?? this.setCode,
    setName: setName ?? this.setName,
    collectorNumber: collectorNumber ?? this.collectorNumber,
    language: language ?? this.language,
    finish: finish ?? this.finish,
    condition: condition ?? this.condition,
    quantity: quantity ?? this.quantity,
    unitPriceUsd: unitPriceUsd ?? this.unitPriceUsd,
    baselinePriceUsd: baselinePriceUsd ?? this.baselinePriceUsd,
    imageUri: imageUri ?? this.imageUri,
    note: note ?? this.note,
  );

  /// Chave natural usada para deduplicar e reconciliar itens entre dispositivos.
  String get naturalKey =>
      '${scryfallId.toLowerCase()}|${setCode.toLowerCase()}|$collectorNumber|${language.toLowerCase()}|${finish.name}';

  factory TradeItem.fromCollectionCard(
    CollectionCard card, {
    int? quantity,
    String note = '',
  }) {
    final qty = (quantity ?? card.quantity).clamp(1, 999);
    final key =
        'col-${card.id ?? ''}-${card.scryfallId}-${card.finish.name}-${card.language}';
    return TradeItem(
      id: key,
      collectionCardId: card.id,
      scryfallId: card.scryfallId,
      name: card.name,
      setCode: card.setCode,
      setName: card.setName,
      collectorNumber: card.collectorNumber,
      language: card.language,
      finish: card.finish,
      condition: card.condition,
      quantity: qty,
      unitPriceUsd: card.unitPriceUsd,
      baselinePriceUsd: card.unitPriceUsd,
      imageUri: card.thumbnailUri ?? card.imageUri,
      note: note.trim(),
    );
  }

  factory TradeItem.fromCardPrint(
    CardPrint print, {
    CardFinish finish = CardFinish.nonfoil,
    int quantity = 1,
    String note = '',
  }) {
    final prices = print.raw['prices'];
    double? unitUsd;
    if (prices is Map) {
      final key = finish == CardFinish.nonfoil
          ? 'usd'
          : finish == CardFinish.foil
          ? 'usd_foil'
          : 'usd_etched';
      unitUsd = double.tryParse(prices[key]?.toString() ?? '');
    }
    return TradeItem(
      id: 'want-${print.id}-${finish.name}-${DateTime.now().microsecondsSinceEpoch}',
      scryfallId: print.id,
      name: print.name,
      setCode: print.setCode,
      setName: print.setName,
      collectorNumber: print.collectorNumber,
      language: print.language,
      finish: finish,
      quantity: quantity.clamp(1, 999),
      unitPriceUsd: unitUsd,
      baselinePriceUsd: unitUsd,
      imageUri: print.thumbnailUri ?? print.imageUri,
      note: note.trim(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'collection_card_id': collectionCardId,
    'scryfall_id': scryfallId,
    'name': name,
    'set_code': setCode,
    'set_name': setName,
    'collector_number': collectorNumber,
    'language': language,
    'finish': finish.name,
    'condition': condition.name,
    'quantity': quantity,
    'unit_price_usd': unitPriceUsd,
    'baseline_price_usd': baselinePriceUsd ?? unitPriceUsd,
    'image_uri': imageUri,
    'note': note,
  };

  factory TradeItem.fromJson(Map<String, dynamic> json) {
    final finishRaw = (json['finish'] as String? ?? 'nonfoil').toLowerCase();
    final finish = CardFinish.values.firstWhere(
      (f) => f.name == finishRaw,
      orElse: () => CardFinish.nonfoil,
    );
    final condRaw = (json['condition'] as String? ?? 'unspecified')
        .toLowerCase();
    final condition = CardCondition.values.firstWhere(
      (c) => c.name == condRaw,
      orElse: () => CardCondition.unspecified,
    );
    final rawUsd = json['unit_price_usd'];
    final unitUsd = rawUsd is num
        ? rawUsd.toDouble()
        : double.tryParse(rawUsd?.toString() ?? '');
    final cleanUnitUsd = unitUsd != null && unitUsd.isFinite && unitUsd >= 0
        ? unitUsd
        : null;
    final rawBaseline = json['baseline_price_usd'];
    final baselineUsd = rawBaseline is num
        ? rawBaseline.toDouble()
        : double.tryParse(rawBaseline?.toString() ?? '');
    final cleanBaselineUsd =
        baselineUsd != null && baselineUsd.isFinite && baselineUsd >= 0
        ? baselineUsd
        : cleanUnitUsd;
    return TradeItem(
      id: (json['id'] as String? ?? '').trim().isEmpty
          ? 'item-${DateTime.now().microsecondsSinceEpoch}'
          : (json['id'] as String).trim(),
      collectionCardId: (json['collection_card_id'] as num?)?.toInt(),
      scryfallId: (json['scryfall_id'] as String? ?? '').trim().toLowerCase(),
      name: (json['name'] as String? ?? 'Carta').trim(),
      setCode: (json['set_code'] as String? ?? '').trim().toLowerCase(),
      setName: (json['set_name'] as String? ?? '').trim(),
      collectorNumber: (json['collector_number'] as String? ?? '').trim(),
      language: (json['language'] as String? ?? 'en').trim().toLowerCase(),
      finish: finish,
      condition: condition,
      quantity: ((json['quantity'] as num?)?.toInt() ?? 1).clamp(1, 999),
      unitPriceUsd: cleanUnitUsd,
      baselinePriceUsd: cleanBaselineUsd,
      imageUri: (json['image_uri'] as String?)?.trim().isEmpty == true
          ? null
          : json['image_uri'] as String?,
      note: (json['note'] as String? ?? '').trim(),
    );
  }
}

/// Vitrine de trocas (Have/Want) atrelada ao perfil de um jogador.
class TradeBinder {
  const TradeBinder({
    this.ownerUsername = '',
    this.shareCode = '',
    this.displayName = '',
    this.bio = '',
    this.have = const [],
    this.want = const [],
    this.updatedAt = 0,
    this.pendingCount = 0,
  });

  final String ownerUsername;
  final String shareCode;
  final String displayName;
  final String bio;
  final List<TradeItem> have;
  final List<TradeItem> want;
  final int updatedAt;
  final int pendingCount;

  TradeBinder copyWith({
    String? ownerUsername,
    String? shareCode,
    String? displayName,
    String? bio,
    List<TradeItem>? have,
    List<TradeItem>? want,
    int? updatedAt,
    int? pendingCount,
  }) => TradeBinder(
    ownerUsername: ownerUsername ?? this.ownerUsername,
    shareCode: shareCode ?? this.shareCode,
    displayName: displayName ?? this.displayName,
    bio: bio ?? this.bio,
    have: have ?? this.have,
    want: want ?? this.want,
    updatedAt: updatedAt ?? this.updatedAt,
    pendingCount: pendingCount ?? this.pendingCount,
  );

  Map<String, dynamic> toJson() => {
    'owner_username': ownerUsername,
    'share_code': shareCode,
    'display_name': displayName,
    'bio': bio,
    'have': have.map((e) => e.toJson()).toList(),
    'want': want.map((e) => e.toJson()).toList(),
    'updated_at': updatedAt,
    'pending_count': pendingCount,
  };

  factory TradeBinder.fromJson(Map<String, dynamic> json) => TradeBinder(
    ownerUsername: (json['owner_username'] as String? ?? '').trim(),
    shareCode: (json['share_code'] as String? ?? '').trim().toUpperCase(),
    displayName: (json['display_name'] as String? ?? '').trim(),
    bio: (json['bio'] as String? ?? '').trim(),
    have: ((json['have'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => TradeItem.fromJson(m.cast<String, dynamic>()))
        .toList(),
    want: ((json['want'] as List?) ?? const [])
        .whereType<Map>()
        .map((m) => TradeItem.fromJson(m.cast<String, dynamic>()))
        .toList(),
    updatedAt: (json['updated_at'] as num?)?.toInt() ?? 0,
    pendingCount: (json['pending_count'] as num?)?.toInt() ?? 0,
  );
}

/// Interesse declarado por alguém (logado ou visitante) em uma carta da lista Have/Want.
class TradeInterest {
  const TradeInterest({
    required this.id,
    required this.shareCode,
    required this.listType,
    required this.itemId,
    required this.card,
    required this.quantity,
    required this.requesterName,
    this.requesterUsername,
    this.contact = '',
    this.message = '',
    this.status = TradeInterestStatus.pending,
    required this.createdAt,
    this.resolvedAt,
  });

  final int id;
  final String shareCode;
  final TradeListType listType;
  final String itemId;
  final TradeItem card;
  final int quantity;
  final String requesterName;
  final String? requesterUsername;
  final String contact;
  final String message;
  final TradeInterestStatus status;
  final int createdAt;
  final int? resolvedAt;

  bool get isPending => status == TradeInterestStatus.pending;
  bool get isGuest =>
      requesterUsername == null || requesterUsername!.trim().isEmpty;

  factory TradeInterest.fromJson(Map<String, dynamic> json) {
    final listRaw = (json['list_type'] as String? ?? 'have').toLowerCase();
    final listType = listRaw == 'want'
        ? TradeListType.want
        : TradeListType.have;
    final statusRaw = (json['status'] as String? ?? 'pending').toLowerCase();
    final status = switch (statusRaw) {
      'accepted' => TradeInterestStatus.accepted,
      'declined' => TradeInterestStatus.declined,
      _ => TradeInterestStatus.pending,
    };
    final cardMap =
        (json['card'] as Map?)?.cast<String, dynamic>() ?? const {};
    return TradeInterest(
      id: (json['id'] as num?)?.toInt() ?? 0,
      shareCode: (json['share_code'] as String? ?? '').trim().toUpperCase(),
      listType: listType,
      itemId: (json['item_id'] as String? ?? '').trim(),
      card: TradeItem.fromJson(cardMap),
      quantity: ((json['quantity'] as num?)?.toInt() ?? 1).clamp(1, 999),
      requesterName: (json['requester_name'] as String? ?? 'Visitante').trim(),
      requesterUsername: (json['requester_username'] as String?)?.trim(),
      contact: (json['contact'] as String? ?? '').trim(),
      message: (json['message'] as String? ?? '').trim(),
      status: status,
      createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
      resolvedAt: (json['resolved_at'] as num?)?.toInt(),
    );
  }
}

class TradeInboxSnapshot {
  const TradeInboxSnapshot({
    required this.interests,
    required this.pendingCount,
  });

  final List<TradeInterest> interests;
  final int pendingCount;
}

class TradeLinkPayload {
  const TradeLinkPayload({required this.code, this.serverUrl});

  final String code;
  final String? serverUrl;
}

/// Normaliza o nome da carta para cruzamento Have × Want (ignora face secundária após `//` e pontuação).
String canonicalTradeCardName(String name) {
  final primary = name.toLowerCase().split('//').first.trim();
  final normalized = primary.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return normalized.isNotEmpty ? normalized : name.trim().toLowerCase();
}

/// Resultado de match automático entre o fichário local e o de um parceiro no servidor.
class TradePartnerMatch {
  const TradePartnerMatch({
    required this.partnerUsername,
    required this.partnerDisplayName,
    required this.shareCode,
    this.theyHaveForYou = const [],
    this.youHaveForThem = const [],
  });

  final String partnerUsername;
  final String partnerDisplayName;
  final String shareCode;
  final List<TradeItem> theyHaveForYou;
  final List<TradeItem> youHaveForThem;

  bool get isMutual => theyHaveForYou.isNotEmpty && youHaveForThem.isNotEmpty;

  int get totalMatches => theyHaveForYou.length + youHaveForThem.length;

  factory TradePartnerMatch.fromJson(Map<String, dynamic> json) =>
      TradePartnerMatch(
        partnerUsername: (json['partner_username'] as String? ?? '').trim(),
        partnerDisplayName:
            (json['partner_display_name'] as String? ?? '').trim(),
        shareCode: (json['share_code'] as String? ?? '').trim().toUpperCase(),
        theyHaveForYou: ((json['they_have_for_you'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => TradeItem.fromJson(m.cast<String, dynamic>()))
            .toList(),
        youHaveForThem: ((json['you_have_for_them'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => TradeItem.fromJson(m.cast<String, dynamic>()))
            .toList(),
      );
}

/// Cruza o fichário local com o fichário público visitado para destacar matches reversos.
({List<TradeItem> theyHaveForMe, List<TradeItem> iHaveForThem})
computeReverseBinderMatch({
  required TradeBinder myBinder,
  required TradeBinder theirBinder,
}) {
  final myWantNames = {
    for (final item in myBinder.want)
      if (item.name.trim().isNotEmpty) canonicalTradeCardName(item.name),
  };
  final theirWantNames = {
    for (final item in theirBinder.want)
      if (item.name.trim().isNotEmpty) canonicalTradeCardName(item.name),
  };
  final theyHaveForMe = [
    for (final item in theirBinder.have)
      if (item.name.trim().isNotEmpty &&
          myWantNames.contains(canonicalTradeCardName(item.name)))
        item,
  ];
  final iHaveForThem = [
    for (final item in myBinder.have)
      if (item.name.trim().isNotEmpty &&
          theirWantNames.contains(canonicalTradeCardName(item.name)))
        item,
  ];
  return (theyHaveForMe: theyHaveForMe, iHaveForThem: iHaveForThem);
}
