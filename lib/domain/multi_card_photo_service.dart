import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../data/sync_client.dart';
import '../recognition/evidence.dart';
import '../recognition/ocr_service.dart';
import '../recognition/printed_name_index.dart';
import 'deck.dart';
import 'deck_categorizer.dart';

class MultiCardScanException implements Exception {
  const MultiCardScanException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class MultiCardScanCandidate {
  const MultiCardScanCandidate({
    required this.id,
    required this.name,
    this.rawText = '',
    this.setCode,
    this.collectorNumber,
    this.quantity = 1,
    this.confidence = 0.85,
    this.selected = true,
    this.matchedCanonicalName,
  });

  final String id;
  final String name;
  final String rawText;
  final String? setCode;
  final String? collectorNumber;
  final int quantity;
  final double confidence;
  final bool selected;
  final String? matchedCanonicalName;

  bool get isMatched =>
      matchedCanonicalName != null && matchedCanonicalName!.isNotEmpty;

  MultiCardScanCandidate copyWith({
    String? id,
    String? name,
    String? rawText,
    String? setCode,
    bool clearSetCode = false,
    String? collectorNumber,
    bool clearCollectorNumber = false,
    int? quantity,
    double? confidence,
    bool? selected,
    String? matchedCanonicalName,
    bool clearMatchedCanonicalName = false,
  }) {
    return MultiCardScanCandidate(
      id: id ?? this.id,
      name: name ?? this.name,
      rawText: rawText ?? this.rawText,
      setCode: clearSetCode ? null : (setCode ?? this.setCode),
      collectorNumber: clearCollectorNumber
          ? null
          : (collectorNumber ?? this.collectorNumber),
      quantity: quantity ?? this.quantity,
      confidence: confidence ?? this.confidence,
      selected: selected ?? this.selected,
      matchedCanonicalName: clearMatchedCanonicalName
          ? null
          : (matchedCanonicalName ?? this.matchedCanonicalName),
    );
  }

  ParsedDeckEntry toParsedDeckEntry({DeckZone zone = DeckZone.mainboard}) {
    final cleanSet = setCode?.trim().toLowerCase();
    final cleanNum = collectorNumber?.trim();
    return ParsedDeckEntry(
      quantity: quantity < 1 ? 1 : quantity,
      name: name.trim(),
      setCode: (cleanSet == null || cleanSet.isEmpty) ? null : cleanSet,
      collectorNumber: (cleanNum == null || cleanNum.isEmpty) ? null : cleanNum,
      zone: zone,
    );
  }
}

class MultiCardScanResult {
  const MultiCardScanResult({
    required this.candidates,
    required this.engine,
    this.detectedRegions = 0,
    this.rawText = '',
    this.usedOfflineFallback = false,
    this.fallbackReason,
  });

  final List<MultiCardScanCandidate> candidates;
  final String engine;
  final int detectedRegions;
  final String rawText;
  final bool usedOfflineFallback;
  final String? fallbackReason;

  List<ParsedDeckEntry> toParsedDeckEntries({
    DeckZone zone = DeckZone.mainboard,
  }) => MultiCardPhotoService.candidatesToEntries(candidates, zone: zone);
}

Uint8List _prepareUploadJpgIsolate(Uint8List rawBytes) {
  if (rawBytes.isEmpty) {
    throw const FormatException('Imagem vazia.');
  }
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw const FormatException('Imagem inválida ou formato não suportado.');
  }
  final oriented = img.bakeOrientation(decoded);
  final maxDim = math.max(oriented.width, oriented.height);
  final resized = maxDim > 1800
      ? (oriented.width >= oriented.height
            ? img.copyResize(
                oriented,
                width: 1800,
                interpolation: img.Interpolation.linear,
              )
            : img.copyResize(
                oriented,
                height: 1800,
                interpolation: img.Interpolation.linear,
              ))
      : oriented;
  return Uint8List.fromList(img.encodeJpg(resized, quality: 88));
}

class MultiCardPhotoService {
  MultiCardPhotoService({
    this.serverUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 35),
    Future<Uint8List> Function(Uint8List bytes)? prepareImage,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _prepareImage = prepareImage;

  final String? serverUrl;
  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final Future<Uint8List> Function(Uint8List bytes)? _prepareImage;

  String get resolvedServerUrl {
    final raw = (serverUrl?.trim().isNotEmpty == true)
        ? serverUrl!.trim()
        : SyncClient.defaultServerUrl;
    final trimmed = raw.replaceAll(RegExp(r'/+$'), '');
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return 'http://$trimmed';
    }
    return trimmed;
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static Future<Uint8List> prepareImageForUpload(Uint8List rawBytes) =>
      compute(_prepareUploadJpgIsolate, rawBytes);

  static Future<PrintedNameIndex?> tryLoadPrintedNameIndex() async {
    try {
      return await PrintedNameIndex.load();
    } catch (_) {
      return null;
    }
  }

  static String? matchCanonicalName(String rawName, PrintedNameIndex? index) {
    final clean = rawName.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (clean.isEmpty || index == null) return null;
    final exact = index.lookup(clean);
    if (exact != null) return exact.englishName;
    final reading = OcrReading(clean, [OcrLine(clean, 0.08, 0.08)]);
    return index.selectTitle(reading);
  }

  static List<MultiCardScanCandidate> normalizeAndDeduplicate(
    Iterable<MultiCardScanCandidate> rawCandidates, {
    PrintedNameIndex? index,
  }) {
    final merged = <String, MultiCardScanCandidate>{};
    var seq = 0;

    for (final raw in rawCandidates) {
      final cleanRawName = raw.name.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (cleanRawName.isEmpty) continue;

      final matched =
          matchCanonicalName(cleanRawName, index) ?? raw.matchedCanonicalName;
      final finalName = (matched != null && matched.isNotEmpty)
          ? matched
          : cleanRawName;

      final rawSet = raw.setCode?.trim().toLowerCase() ?? '';
      final normSet = rawSet.isEmpty ? null : rawSet;

      final rawNum = raw.collectorNumber?.trim() ?? '';
      final normNum = rawNum.isEmpty ? null : canonicalNumber(rawNum);

      final qty = raw.quantity < 1 ? 1 : raw.quantity;
      final conf = raw.confidence.clamp(0.0, 1.0).toDouble();
      final key =
          '${finalName.toLowerCase()}|${normSet ?? ''}|${normNum ?? ''}';

      final existing = merged[key];
      if (existing != null) {
        merged[key] = existing.copyWith(
          quantity: existing.quantity + qty,
          confidence: math.max(existing.confidence, conf),
          selected: existing.selected || raw.selected,
          matchedCanonicalName: existing.matchedCanonicalName ?? matched,
        );
      } else {
        final id = raw.id.trim().isNotEmpty ? raw.id.trim() : 'card_${seq++}';
        merged[key] = MultiCardScanCandidate(
          id: id,
          name: finalName,
          rawText: raw.rawText.trim().isEmpty ? cleanRawName : raw.rawText,
          setCode: normSet,
          collectorNumber: normNum,
          quantity: qty,
          confidence: conf,
          selected: raw.selected,
          matchedCanonicalName: matched,
        );
      }
    }

    return List<MultiCardScanCandidate>.unmodifiable(merged.values);
  }

  static List<ParsedDeckEntry> candidatesToEntries(
    Iterable<MultiCardScanCandidate> candidates, {
    DeckZone zone = DeckZone.mainboard,
  }) {
    return [
      for (final c in candidates)
        if (c.selected && c.quantity > 0 && c.name.trim().isNotEmpty)
          c.toParsedDeckEntry(zone: zone),
    ];
  }

  static MultiCardScanResult parseTextList(
    String rawText, {
    PrintedNameIndex? index,
    String engine = 'manual_text',
    bool usedOfflineFallback = false,
    String? fallbackReason,
  }) {
    final parsed = DeckListCodec.parseOcrText(rawText);
    final rawCandidates = <MultiCardScanCandidate>[
      for (var i = 0; i < parsed.length; i++)
        MultiCardScanCandidate(
          id: 'txt_$i',
          name: parsed[i].name,
          rawText: parsed[i].name,
          setCode: parsed[i].setCode,
          collectorNumber: parsed[i].collectorNumber,
          quantity: parsed[i].quantity,
          confidence: usedOfflineFallback ? 0.6 : 0.95,
        ),
    ];
    final normalized = normalizeAndDeduplicate(rawCandidates, index: index);
    return MultiCardScanResult(
      candidates: normalized,
      engine: engine,
      detectedRegions: 0,
      rawText: rawText,
      usedOfflineFallback: usedOfflineFallback,
      fallbackReason: fallbackReason,
    );
  }

  Future<MultiCardScanResult> scanImage(
    Uint8List bytes, {
    PrintedNameIndex? index,
    int maxCards = 25,
  }) async {
    final prepared = _prepareImage != null
        ? await _prepareImage(bytes)
        : await prepareImageForUpload(bytes);
    final endpoint = Uri.parse('$resolvedServerUrl/ocr/multi-cards');

    late final http.Response response;
    try {
      response = await _client
          .post(
            endpoint,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'image_base64': base64Encode(prepared),
              'max_cards': maxCards.clamp(1, 40),
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const MultiCardScanException(
        'Tempo esgotado ao processar a foto no servidor OCR.',
      );
    } catch (error) {
      throw MultiCardScanException(
        'Não foi possível conectar ao servidor OCR ($resolvedServerUrl): $error',
      );
    }

    Map<String, dynamic> decoded = const {};
    try {
      final rawDecoded = jsonDecode(response.body);
      if (rawDecoded is Map<String, dynamic>) {
        decoded = rawDecoded;
      }
    } catch (_) {}

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final serverErr = decoded['error'] as String?;
      throw MultiCardScanException(
        serverErr ??
            'Falha ao reconhecer cartas no servidor (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final engine = (decoded['engine'] as String? ?? 'opencv+tesseract').trim();
    final detectedRegions =
        (decoded['detected_regions'] as num?)?.toInt() ?? 0;
    final rawText = decoded['raw_text'] as String? ?? '';
    final rawCards = decoded['cards'] as List? ?? const [];

    final rawCandidates = <MultiCardScanCandidate>[];
    for (var i = 0; i < rawCards.length; i++) {
      final item = rawCards[i];
      if (item is! Map) continue;
      final map = item.cast<String, dynamic>();
      final name = (map['name'] as String? ?? '').trim();
      if (name.isEmpty) continue;
      final qty = (map['quantity'] as num?)?.toInt() ?? 1;
      final conf = (map['confidence'] as num?)?.toDouble() ?? 0.85;
      rawCandidates.add(
        MultiCardScanCandidate(
          id: 'srv_$i',
          name: name,
          rawText: (map['raw_text'] as String? ?? name).trim(),
          setCode: (map['set_code'] as String?)?.trim(),
          collectorNumber: (map['collector_number'] as String?)?.trim(),
          quantity: qty < 1 ? 1 : qty,
          confidence: conf,
        ),
      );
    }

    if (rawCandidates.isEmpty && rawText.trim().isNotEmpty) {
      return parseTextList(
        rawText,
        index: index,
        engine: engine,
      );
    }

    final normalized = normalizeAndDeduplicate(rawCandidates, index: index);
    return MultiCardScanResult(
      candidates: normalized,
      engine: engine,
      detectedRegions: detectedRegions,
      rawText: rawText,
    );
  }

  Future<MultiCardScanResult> scanImageWithFallback(
    Uint8List bytes, {
    PrintedNameIndex? index,
    Future<String> Function(Uint8List bytes)? localOcrFallback,
    int maxCards = 25,
  }) async {
    try {
      final result = await scanImage(bytes, index: index, maxCards: maxCards);
      if (result.candidates.isNotEmpty || localOcrFallback == null) {
        return result;
      }
      final offlineText = await localOcrFallback(bytes);
      final parsed = parseTextList(
        offlineText,
        index: index,
        engine: 'mlkit_offline',
        usedOfflineFallback: true,
        fallbackReason: 'Nenhuma carta retornada pelo servidor; leitura local aplicada.',
      );
      return parsed.candidates.isNotEmpty ? parsed : result;
    } on FormatException {
      rethrow;
    } catch (error) {
      if (localOcrFallback != null) {
        final offlineText = await localOcrFallback(bytes);
        return parseTextList(
          offlineText,
          index: index,
          engine: 'mlkit_offline',
          usedOfflineFallback: true,
          fallbackReason: error.toString(),
        );
      }
      if (error is MultiCardScanException) rethrow;
      throw MultiCardScanException(error.toString());
    }
  }
}
