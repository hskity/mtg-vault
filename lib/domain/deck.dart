import 'dart:convert';

import 'collection_card.dart';

enum DeckFormat {
  commander('Commander / EDH', targetSize: 100, isSingleton: true, hasCommander: true),
  standard('Standard', targetSize: 60, isSingleton: false, hasCommander: false),
  pioneer('Pioneer', targetSize: 60, isSingleton: false, hasCommander: false),
  modern('Modern', targetSize: 60, isSingleton: false, hasCommander: false),
  pauper('Pauper', targetSize: 60, isSingleton: false, hasCommander: false),
  legacy('Legacy', targetSize: 60, isSingleton: false, hasCommander: false),
  vintage('Vintage', targetSize: 60, isSingleton: false, hasCommander: false),
  brawl('Brawl', targetSize: 100, isSingleton: true, hasCommander: true),
  casual('Casual / Livre', targetSize: 60, isSingleton: false, hasCommander: false);

  const DeckFormat(
    this.label, {
    required this.targetSize,
    required this.isSingleton,
    required this.hasCommander,
  });

  final String label;
  final int targetSize;
  final bool isSingleton;
  final bool hasCommander;

  static DeckFormat? tryParse(String? raw) {
    final normalized = (raw ?? '')
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (normalized.isEmpty) return null;
    return switch (normalized) {
      'commander' ||
      'commanderedh' ||
      'edh' ||
      'commanderprecons' ||
      'duel' ||
      'duelcommander' ||
      '1v1commander' ||
      'pauperedh' ||
      'pedh' ||
      'preedh' ||
      'oathbreaker' ||
      'cedh' => DeckFormat.commander,
      'brawl' ||
      'historicbrawl' ||
      'standardbrawl' ||
      'friendlybrawl' => DeckFormat.brawl,
      'standard' || 'alchemy' || 'future' || 'futurestandard' => DeckFormat.standard,
      'pioneer' || 'explorer' || 'historic' => DeckFormat.pioneer,
      'modern' || 'timeless' => DeckFormat.modern,
      'pauper' => DeckFormat.pauper,
      'legacy' || 'premodern' || 'oldschool' => DeckFormat.legacy,
      'vintage' => DeckFormat.vintage,
      'casual' ||
      'casuallivre' ||
      'free' ||
      'custom' ||
      'none' ||
      'gladiator' ||
      'penny' ||
      'pennydreadful' ||
      'frontier' ||
      'kitchentable' => DeckFormat.casual,
      _ => null,
    };
  }
}

enum DeckZone {
  commander('Comandante'),
  mainboard('Deck Principal'),
  sideboard('Sideboard'),
  maybeboard('Maybeboard');

  const DeckZone(this.label);
  final String label;
}

/// Marcadores visuais por carta, inspirados nos Color Tags do Archidekt.
enum DeckCardTag {
  none('Sem marcador', 0x00000000),
  core('Essencial', 0xFF4CAF50),
  testing('Em teste', 0xFFFFB300),
  cut('Possível corte', 0xFFE53935),
  combo('Peça de combo', 0xFF29B6F6),
  upgrade('Upgrade / Falta', 0xFFAB47BC);

  const DeckCardTag(this.label, this.colorValue);
  final String label;
  final int colorValue;
}

class Deck {
  Deck({
    this.id,
    required String name,
    this.format = DeckFormat.commander,
    this.description = '',
    List<String> tags = const [],
    List<String> customCategories = const [],
    required this.createdAt,
    required this.updatedAt,
  }) : name = name.trim(),
       tags = List.unmodifiable(
         tags.map((t) => t.trim()).where((t) => t.isNotEmpty).toSet(),
       ),
       customCategories = List.unmodifiable(
         customCategories
             .map((c) => c.trim())
             .where((c) => c.isNotEmpty)
             .toSet(),
       ) {
    if (this.name.isEmpty) {
      throw ArgumentError('O nome do deck é obrigatório.');
    }
  }

  final int? id;
  final String name;
  final DeckFormat format;
  final String description;
  final List<String> tags;
  final List<String> customCategories;
  final DateTime createdAt;
  final DateTime updatedAt;

  static const suggestedTags = [
    'Tribal',
    'Tokens',
    'Voltron',
    'Spellslinger',
    'Aristocrats',
    'Control',
    'Aggro',
    'Combo',
    'Ramp',
    'Budget',
    'cEDH',
    'Artifacts',
    'Enchantress',
    'Reanimator',
    'Landfall',
    'Blink',
    'Burn',
  ];

  Deck copyWith({
    int? id,
    String? name,
    DeckFormat? format,
    String? description,
    List<String>? tags,
    List<String>? customCategories,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => Deck(
    id: id ?? this.id,
    name: name ?? this.name,
    format: format ?? this.format,
    description: description ?? this.description,
    tags: tags ?? this.tags,
    customCategories: customCategories ?? this.customCategories,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'name': name,
    'format': format.name,
    'description': description,
    'tags': jsonEncode(tags),
    'custom_categories': jsonEncode(customCategories),
    'created_at': createdAt.toUtc().millisecondsSinceEpoch,
    'updated_at': updatedAt.toUtc().millisecondsSinceEpoch,
  };

  factory Deck.fromRow(Map<String, Object?> row) => Deck(
    id: row['id'] as int,
    name: row['name'] as String,
    format: DeckFormat.values.firstWhere(
      (f) => f.name == row['format'],
      orElse: () => DeckFormat.commander,
    ),
    description: row['description'] as String? ?? '',
    tags: _decodeStringList(row['tags']),
    customCategories: _decodeStringList(row['custom_categories']),
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      row['created_at'] as int,
      isUtc: true,
    ),
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      row['updated_at'] as int,
      isUtc: true,
    ),
  );
}

class DeckCard {
  DeckCard({
    this.id,
    required this.deckId,
    required String scryfallId,
    required String name,
    required String setCode,
    required String collectorNumber,
    String language = 'en',
    this.finish = CardFinish.nonfoil,
    this.zone = DeckZone.mainboard,
    this.quantity = 1,
    String primaryCategory = 'Outros',
    List<String> categories = const [],
    this.colorTag = DeckCardTag.none,
    this.imageUri,
    this.cardJson,
    this.note = '',
  }) : scryfallId = scryfallId.trim().toLowerCase(),
       name = name.trim(),
       setCode = setCode.trim().toLowerCase(),
       collectorNumber = collectorNumber.trim(),
       language = language.trim().isEmpty
           ? 'en'
           : language.trim().toLowerCase(),
       primaryCategory = primaryCategory.trim().isEmpty
           ? 'Outros'
           : primaryCategory.trim(),
       categories = List.unmodifiable({
         primaryCategory.trim().isEmpty ? 'Outros' : primaryCategory.trim(),
         ...categories.map((c) => c.trim()).where((c) => c.isNotEmpty),
       }) {
    if (deckId < 1 || this.scryfallId.isEmpty || this.name.isEmpty) {
      throw ArgumentError('Dados básicos da carta no deck são obrigatórios.');
    }
    if (quantity < 1) {
      throw ArgumentError.value(quantity, 'quantity', 'Deve ser positiva.');
    }
  }

  final int? id;
  final int deckId;
  final String scryfallId;
  final String name;
  final String setCode;
  final String collectorNumber;
  final String language;
  final CardFinish finish;
  final DeckZone zone;
  final int quantity;
  final String primaryCategory;
  final List<String> categories;
  final DeckCardTag colorTag;
  final String? imageUri;
  final String? cardJson;
  final String note;

  late final Map<String, dynamic> metadata = Map.unmodifiable(
    cardJson == null || cardJson!.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(cardJson!) as Map<String, dynamic>,
  );

  String? get thumbnailUri {
    final data = metadata;
    final faces = data['card_faces'] as List? ?? [];
    final images =
        data['image_uris'] ??
        (faces.isEmpty ? null : faces.first['image_uris']);
    return images is Map ? images['small'] as String? ?? imageUri : imageUri;
  }

  String get typeLine => metadata['type_line'] as String? ?? '';

  String get oracleText {
    final direct = metadata['oracle_text'] as String?;
    if (direct != null && direct.isNotEmpty) return direct;
    return (metadata['card_faces'] as List? ?? [])
        .map((face) => face['oracle_text'] as String? ?? '')
        .join('\n');
  }

  String get manaCost {
    final direct = metadata['mana_cost'] as String?;
    if (direct != null && direct.isNotEmpty) return direct;
    final faces = metadata['card_faces'] as List? ?? [];
    return faces.isEmpty ? '' : (faces.first['mana_cost'] as String? ?? '');
  }

  double get cmc => (metadata['cmc'] as num?)?.toDouble() ?? 0.0;

  String get rarity => metadata['rarity'] as String? ?? '';

  List<String> get colors {
    final data = metadata;
    if (data['colors'] is List) return (data['colors'] as List).cast<String>();
    return (data['card_faces'] as List? ?? [])
        .expand((face) => (face['colors'] as List? ?? []).cast<String>())
        .toSet()
        .toList();
  }

  List<String> get colorIdentity =>
      (metadata['color_identity'] as List? ?? []).cast<String>();

  bool get isLand => typeLine.toLowerCase().contains('land');

  double? get unitPriceUsd {
    final prices = metadata['prices'];
    if (prices is! Map) return null;
    final key = switch (finish) {
      CardFinish.nonfoil => 'usd',
      CardFinish.foil => 'usd_foil',
      CardFinish.etched => 'usd_etched',
    };
    return double.tryParse(prices[key]?.toString() ?? '') ??
        double.tryParse(prices['usd']?.toString() ?? '');
  }

  DeckCard copyWith({
    int? id,
    int? deckId,
    String? scryfallId,
    String? name,
    String? setCode,
    String? collectorNumber,
    String? language,
    CardFinish? finish,
    DeckZone? zone,
    int? quantity,
    String? primaryCategory,
    List<String>? categories,
    DeckCardTag? colorTag,
    String? imageUri,
    String? cardJson,
    String? note,
  }) => DeckCard(
    id: id ?? this.id,
    deckId: deckId ?? this.deckId,
    scryfallId: scryfallId ?? this.scryfallId,
    name: name ?? this.name,
    setCode: setCode ?? this.setCode,
    collectorNumber: collectorNumber ?? this.collectorNumber,
    language: language ?? this.language,
    finish: finish ?? this.finish,
    zone: zone ?? this.zone,
    quantity: quantity ?? this.quantity,
    primaryCategory: primaryCategory ?? this.primaryCategory,
    categories: categories ?? this.categories,
    colorTag: colorTag ?? this.colorTag,
    imageUri: imageUri ?? this.imageUri,
    cardJson: cardJson ?? this.cardJson,
    note: note ?? this.note,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'deck_id': deckId,
    'scryfall_id': scryfallId,
    'name': name,
    'set_code': setCode,
    'collector_number': collectorNumber,
    'language': language,
    'finish': finish.name,
    'zone': zone.name,
    'quantity': quantity,
    'primary_category': primaryCategory,
    'categories': jsonEncode(categories),
    'color_tag': colorTag.name,
    'image_uri': imageUri,
    'card_json': cardJson,
    'note': note,
  };

  factory DeckCard.fromRow(Map<String, Object?> row) => DeckCard(
    id: row['id'] as int,
    deckId: row['deck_id'] as int,
    scryfallId: row['scryfall_id'] as String,
    name: row['name'] as String,
    setCode: row['set_code'] as String,
    collectorNumber: row['collector_number'] as String,
    language: (row['language'] as String?)?.trim().isNotEmpty == true
        ? (row['language'] as String).trim().toLowerCase()
        : 'en',
    finish: CardFinish.values.firstWhere(
      (f) => f.name == row['finish'],
      orElse: () => CardFinish.nonfoil,
    ),
    zone: DeckZone.values.firstWhere(
      (z) => z.name == row['zone'],
      orElse: () => DeckZone.mainboard,
    ),
    quantity: row['quantity'] as int,
    primaryCategory: row['primary_category'] as String? ?? 'Outros',
    categories: _decodeStringList(row['categories']),
    colorTag: DeckCardTag.values.firstWhere(
      (t) => t.name == row['color_tag'],
      orElse: () => DeckCardTag.none,
    ),
    imageUri: row['image_uri'] as String?,
    cardJson: row['card_json'] as String?,
    note: row['note'] as String? ?? '',
  );
}

List<String> _decodeStringList(Object? raw) {
  if (raw is! String || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded.whereType<String>().toList(growable: false);
    }
  } catch (_) {}
  return const [];
}
