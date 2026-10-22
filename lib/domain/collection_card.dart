import 'dart:convert';

enum CardFinish { nonfoil, foil, etched }

enum CardCondition { unspecified, nm, lp, mp, hp, dmg }

/// Uma impressão física, em um idioma e acabamento específicos.
class CollectionCard {
  CollectionCard({
    this.id,
    this.collectionId = 1,
    required String scryfallId,
    required String name,
    required String setName,
    required String setCode,
    required String collectorNumber,
    required String language,
    required this.finish,
    this.quantity = 1,
    this.condition = CardCondition.unspecified,
    required this.dateAdded,
    this.imageUri,
    this.cardJson,
    this.priceDate,
  }) : scryfallId = scryfallId.trim().toLowerCase(),
       name = name.trim(),
       setName = setName.trim(),
       setCode = setCode.trim().toLowerCase(),
       collectorNumber = collectorNumber.trim(),
       language = language.trim().toLowerCase() {
    if (collectionId < 1 ||
        this.scryfallId.isEmpty ||
        this.name.isEmpty ||
        this.setName.isEmpty ||
        this.setCode.isEmpty ||
        this.collectorNumber.isEmpty ||
        this.language.isEmpty) {
      throw ArgumentError('Os dados da impressão são obrigatórios.');
    }
    if (quantity < 1) {
      throw ArgumentError.value(quantity, 'quantity', 'Deve ser positiva.');
    }
    if (id != null && id! < 1) {
      throw ArgumentError.value(id, 'id', 'Deve ser positivo.');
    }
  }

  final int? id;
  final int collectionId;
  String get englishName => metadata['name'] as String? ?? name;
  String? get thumbnailUri {
    final data = metadata;
    final faces = data['card_faces'] as List? ?? [];
    final images =
        data['image_uris'] ??
        (faces.isEmpty ? null : faces.first['image_uris']);
    return images is Map ? images['small'] as String? ?? imageUri : imageUri;
  }

  final String scryfallId;
  final String name;
  final String setName;
  final String setCode;
  final String collectorNumber;
  final String language;
  final CardFinish finish;
  final int quantity;
  final CardCondition condition;
  final String? imageUri;
  final DateTime dateAdded;
  final String? cardJson;
  final DateTime? priceDate;
  // Immutable cardJson allows one decode per row, shared by filters and export.
  late final Map<String, dynamic> metadata = Map.unmodifiable(
    cardJson == null
        ? <String, dynamic>{}
        : jsonDecode(cardJson!) as Map<String, dynamic>,
  );
  String get rarity => metadata['rarity'] as String? ?? '';
  String get typeLine => metadata['type_line'] as String? ?? '';
  List<String> get colors {
    final data = metadata;
    if (data['colors'] is List) return (data['colors'] as List).cast<String>();
    return (data['card_faces'] as List? ?? [])
        .expand((face) => (face['colors'] as List? ?? []).cast<String>())
        .toSet()
        .toList();
  }

  double? get unitPriceUsd {
    final prices = metadata['prices'];
    final key = finish == CardFinish.nonfoil
        ? 'usd'
        : finish == CardFinish.foil
        ? 'usd_foil'
        : 'usd_etched';
    return prices is Map
        ? double.tryParse(prices[key]?.toString() ?? '')
        : null;
  }

  bool get foil => finish != CardFinish.nonfoil;

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'collection_id': collectionId,
    'scryfall_id': scryfallId,
    'name': name,
    'set_name': setName,
    'set_code': setCode,
    'collector_number': collectorNumber,
    'language': language,
    'foil': foil ? 1 : 0,
    'finish': finish.name,
    'quantity': quantity,
    'condition': condition.name,
    'image_uri': imageUri,
    'date_added': dateAdded.toUtc().millisecondsSinceEpoch,
    'card_json': cardJson,
    'price_date': priceDate?.toUtc().millisecondsSinceEpoch,
  };

  factory CollectionCard.fromRow(Map<String, Object?> row) => CollectionCard(
    id: row['id'] as int,
    collectionId: row['collection_id'] as int? ?? 1,
    scryfallId: row['scryfall_id'] as String,
    name: row['name'] as String,
    setName: row['set_name'] as String,
    setCode: row['set_code'] as String,
    collectorNumber: row['collector_number'] as String,
    language: row['language'] as String,
    finish: CardFinish.values.byName(row['finish'] as String),
    quantity: row['quantity'] as int,
    condition: CardCondition.values.byName(row['condition'] as String),
    imageUri: row['image_uri'] as String?,
    cardJson: row['card_json'] as String?,
    priceDate: row['price_date'] == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            row['price_date'] as int,
            isUtc: true,
          ),
    dateAdded: DateTime.fromMillisecondsSinceEpoch(
      row['date_added'] as int,
      isUtc: true,
    ),
  );
}
