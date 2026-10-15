import 'dart:convert';

import 'collection_card.dart';

/// Dados da impressão retornada pelo Scryfall; JSON completo preservado.
class CardPrint {
  CardPrint(Map<String, dynamic> json)
    : raw = Map<String, dynamic>.unmodifiable(json) {
    if (id.isEmpty ||
        name.isEmpty ||
        setCode.isEmpty ||
        collectorNumber.isEmpty) {
      throw const FormatException('Impressão incompleta recebida do Scryfall.');
    }
  }

  final Map<String, dynamic> raw;
  String get id => raw['id'] as String? ?? '';
  String get oracleId {
    final id = raw['oracle_id'] as String?;
    if (id != null && id.isNotEmpty) return id;
    final ids = faces.map((f) => f['oracle_id']).whereType<String>().toSet();
    return ids.length == 1 ? ids.single : '';
  }

  String get name => raw['name'] as String? ?? '';
  String get displayName =>
      raw['printed_name'] as String? ?? raw['flavor_name'] as String? ?? name;
  Set<String> get recognitionNames {
    final names = <String>{
      name,
      displayName,
      if (raw['flavor_name'] is String) raw['flavor_name'] as String,
      ...faces.expand(
        (f) => [
          for (final field in ['name', 'printed_name', 'flavor_name'])
            if (f[field] is String) f[field] as String,
        ],
      ),
    };
    return {
      ...names,
      for (final value in names)
        ...value.split(' // ').where((n) => n.isNotEmpty),
    };
  }

  String get setName => raw['set_name'] as String? ?? '';
  String get setCode => raw['set'] as String? ?? '';
  String get collectorNumber => raw['collector_number'] as String? ?? '';
  String get language => raw['lang'] as String? ?? '';
  String get rarity => raw['rarity'] as String? ?? '';
  String get typeLine => raw['type_line'] as String? ?? '';
  String get oracleText =>
      raw['oracle_text'] as String? ??
      faces.map((face) => face['oracle_text'] as String? ?? '').join('\n');
  List<Map<String, dynamic>> get faces =>
      (raw['card_faces'] as List? ?? []).cast<Map<String, dynamic>>();
  List<String> get colors => raw['colors'] is List
      ? (raw['colors'] as List).cast<String>()
      : faces
            .expand((face) => (face['colors'] as List? ?? []).cast<String>())
            .toSet()
            .toList();
  List<String> get finishes => (raw['finishes'] as List? ?? []).cast<String>();
  bool get isPaper => (raw['games'] as List? ?? []).contains('paper');
  String? get imageUri {
    final images =
        raw['image_uris'] ?? (faces.isEmpty ? null : faces.first['image_uris']);
    return images is Map ? images['normal'] as String? : null;
  }

  String? get thumbnailUri {
    final images =
        raw['image_uris'] ?? (faces.isEmpty ? null : faces.first['image_uris']);
    return images is Map ? (images['small'] as String? ?? imageUri) : null;
  }

  List<String> get variants => [
    if (raw['border_color'] == 'borderless') 'borderless',
    if (raw['full_art'] == true) 'full_art',
    if (raw['promo'] == true) 'promo',
    ...(raw['frame_effects'] as List? ?? []).cast<String>(),
  ];

  double? priceUsd(CardFinish finish) {
    final key = switch (finish) {
      CardFinish.nonfoil => 'usd',
      CardFinish.foil => 'usd_foil',
      CardFinish.etched => 'usd_etched',
    };
    final prices = raw['prices'];
    return prices is Map
        ? double.tryParse(prices[key]?.toString() ?? '')
        : null;
  }

  CollectionCard toCollection({
    required CardFinish finish,
    required DateTime dateAdded,
    int quantity = 1,
    int collectionId = 1,
    String? language,
    CardCondition condition = CardCondition.unspecified,
    DateTime? priceDate,
  }) {
    if (!isPaper || !finishes.contains(finish.name)) {
      throw ArgumentError('Acabamento físico indisponível nesta impressão.');
    }
    return CollectionCard(
      scryfallId: id,
      collectionId: collectionId,
      name: displayName,
      setName: setName,
      setCode: setCode,
      collectorNumber: collectorNumber,
      language: language ?? this.language,
      finish: finish,
      quantity: quantity,
      condition: condition,
      imageUri: imageUri,
      dateAdded: dateAdded,
      cardJson: jsonEncode(raw),
      priceDate: priceDate,
    );
  }
}
