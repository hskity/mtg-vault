import 'dart:convert';

import 'package:flutter/material.dart';

import '../../data/sync_client.dart';

/// Parsed payload from a room QR code or plain room code string.
class RoomQrPayload {
  const RoomQrPayload({
    this.serverUrl,
    required this.code,
    this.token,
  });

  final String? serverUrl;
  final String code;
  final String? token;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RoomQrPayload &&
          serverUrl == other.serverUrl &&
          code == other.code &&
          token == other.token;

  @override
  int get hashCode => Object.hash(serverUrl, code, token);
}

/// Encodes and parses live match room links (HTTPS web links, legacy
/// `mtgvault://room?server=...&code=...&token=...`, and plain room codes).
abstract final class RoomQrCodec {
  static const externalWebAppUrl =
      'https://skity-midia.tail04bcb5.ts.net/vault/';

  static final RegExp _plainCodePattern = RegExp(r'^[A-Za-z0-9]{4,12}$');

  static String encode(
    RoomQrPayload payload, {
    bool preferWebLink = true,
  }) {
    final cleanServer =
        (payload.serverUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    final cleanCode = payload.code.trim().toUpperCase();
    final cleanToken = payload.token?.trim();

    if (preferWebLink) {
      final externalServer =
          cleanServer.toLowerCase() == SyncClient.localLanServerUrl
          ? SyncClient.externalTunnelServerUrl
          : cleanServer;
      return Uri.parse(externalWebAppUrl)
          .replace(
            queryParameters: {
              'room': cleanCode,
              if (externalServer.isNotEmpty) 'server': externalServer,
              if (cleanToken != null && cleanToken.isNotEmpty)
                'token': cleanToken,
            },
          )
          .toString();
    }

    return Uri(
      scheme: 'mtgvault',
      host: 'room',
      queryParameters: {
        if (cleanServer.isNotEmpty) 'server': cleanServer,
        'code': cleanCode,
        if (cleanToken != null && cleanToken.isNotEmpty) 'token': cleanToken,
      },
    ).toString();
  }

  static RoomQrPayload? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    if (_plainCodePattern.hasMatch(trimmed)) {
      return RoomQrPayload(code: trimmed.toUpperCase());
    }

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'http' || scheme == 'https') {
      final qRoom = uri.queryParameters['room']?.trim() ?? '';
      final qCode = uri.queryParameters['code']?.trim() ?? '';
      final rawCode = qRoom.isNotEmpty ? qRoom : qCode;
      if (!_plainCodePattern.hasMatch(rawCode)) {
        return null;
      }
      final rawServer = uri.queryParameters['server']
          ?.trim()
          .replaceAll(RegExp(r'/+$'), '');
      final rawToken = uri.queryParameters['token']?.trim();
      return RoomQrPayload(
        serverUrl:
            (rawServer == null || rawServer.isEmpty) ? null : rawServer,
        code: rawCode.toUpperCase(),
        token: (rawToken == null || rawToken.isEmpty) ? null : rawToken,
      );
    }

    if (scheme != 'mtgvault') {
      return null;
    }

    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    if (host != 'room' && path != '/room' && path != 'room') {
      return null;
    }

    final qCode = uri.queryParameters['code']?.trim() ?? '';
    final qRoom = uri.queryParameters['room']?.trim() ?? '';
    final rawCode = qCode.isNotEmpty ? qCode : qRoom;
    if (!_plainCodePattern.hasMatch(rawCode)) {
      return null;
    }

    final rawServer = uri.queryParameters['server']
        ?.trim()
        .replaceAll(RegExp(r'/+$'), '');
    final rawToken = uri.queryParameters['token']?.trim();
    return RoomQrPayload(
      serverUrl: (rawServer == null || rawServer.isEmpty) ? null : rawServer,
      code: rawCode.toUpperCase(),
      token: (rawToken == null || rawToken.isEmpty) ? null : rawToken,
    );
  }

  static RoomQrPayload? parse(String raw) => tryParse(raw);
}

/// Configurable tactical life shortcut in Companion View.
class CompanionHotkey {
  const CompanionHotkey({
    required this.label,
    required this.selfDelta,
    required this.opponentsDelta,
    this.drainPerOpponent = false,
  });

  final String label;
  final int selfDelta;
  final int opponentsDelta;
  final bool drainPerOpponent;

  static const int slotCount = 3;

  static const List<CompanionHotkey> defaults = [
    CompanionHotkey(
      label: 'Drenar (-1/+1)',
      selfDelta: 1,
      opponentsDelta: -1,
      drainPerOpponent: true,
    ),
    CompanionHotkey(
      label: '-1 Oponentes',
      selfDelta: 0,
      opponentsDelta: -1,
    ),
    CompanionHotkey(
      label: '+2 Vida',
      selfDelta: 2,
      opponentsDelta: 0,
    ),
  ];

  static const List<CompanionHotkey> presets = [
    CompanionHotkey(
      label: 'Drenar (-1/+1)',
      selfDelta: 1,
      opponentsDelta: -1,
      drainPerOpponent: true,
    ),
    CompanionHotkey(
      label: 'Drenar fixo',
      selfDelta: 1,
      opponentsDelta: -1,
      drainPerOpponent: false,
    ),
    CompanionHotkey(
      label: '-1 Oponentes',
      selfDelta: 0,
      opponentsDelta: -1,
    ),
    CompanionHotkey(
      label: '-2 Oponentes',
      selfDelta: 0,
      opponentsDelta: -2,
    ),
    CompanionHotkey(
      label: '-1 Todos',
      selfDelta: -1,
      opponentsDelta: -1,
    ),
    CompanionHotkey(
      label: '+2 Vida',
      selfDelta: 2,
      opponentsDelta: 0,
    ),
  ];

  CompanionHotkey copyWith({
    String? label,
    int? selfDelta,
    int? opponentsDelta,
    bool? drainPerOpponent,
  }) => CompanionHotkey(
    label: label ?? this.label,
    selfDelta: selfDelta ?? this.selfDelta,
    opponentsDelta: opponentsDelta ?? this.opponentsDelta,
    drainPerOpponent: drainPerOpponent ?? this.drainPerOpponent,
  );

  String summaryText() {
    final parts = <String>[];
    if (opponentsDelta != 0) {
      parts.add('${_signed(opponentsDelta)} op');
    }
    if (selfDelta != 0) {
      parts.add(
        drainPerOpponent
            ? '${_signed(selfDelta)}/op você'
            : '${_signed(selfDelta)} você',
      );
    }
    return parts.isEmpty ? 'Sem efeito' : parts.join(' • ');
  }

  static String _signed(int value) => value > 0 ? '+$value' : '$value';

  Map<String, dynamic> toJson() => {
    'label': label,
    'self_delta': selfDelta,
    'opponents_delta': opponentsDelta,
    'drain_per_opponent': drainPerOpponent,
  };

  factory CompanionHotkey.fromJson(Map<String, dynamic> json) {
    final rawLabel = (json['label'] as String? ?? '').trim();
    return CompanionHotkey(
      label: rawLabel.isEmpty ? 'Atalho' : rawLabel,
      selfDelta: (json['self_delta'] as num?)?.toInt() ?? 0,
      opponentsDelta: (json['opponents_delta'] as num?)?.toInt() ?? 0,
      drainPerOpponent: json['drain_per_opponent'] == true,
    );
  }

  static String encodeList(List<CompanionHotkey> hotkeys) =>
      jsonEncode([for (final h in hotkeys) h.toJson()]);

  static List<CompanionHotkey> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return List<CompanionHotkey>.from(defaults);
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return List<CompanionHotkey>.from(defaults);
      final parsed = <CompanionHotkey>[];
      for (final item in decoded) {
        if (item is Map) {
          parsed.add(CompanionHotkey.fromJson(item.cast<String, dynamic>()));
        }
      }
      if (parsed.isEmpty) return List<CompanionHotkey>.from(defaults);
      while (parsed.length < slotCount) {
        parsed.add(defaults[parsed.length]);
      }
      return parsed.take(slotCount).toList();
    } catch (_) {
      return List<CompanionHotkey>.from(defaults);
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CompanionHotkey &&
          label == other.label &&
          selfDelta == other.selfDelta &&
          opponentsDelta == other.opponentsDelta &&
          drainPerOpponent == other.drainPerOpponent;

  @override
  int get hashCode =>
      Object.hash(label, selfDelta, opponentsDelta, drainPerOpponent);
}

/// Toggleable reminder chip for upkeep/draw/combat/end-step or custom triggers.
class TriggerFlag {
  const TriggerFlag({
    required this.id,
    required this.label,
    this.active = false,
    this.isCustom = false,
  });

  final String id;
  final String label;
  final bool active;
  final bool isCustom;

  static List<TriggerFlag> defaults() => const [
    TriggerFlag(id: 'upkeep', label: 'Upkeep'),
    TriggerFlag(id: 'draw', label: 'Compra'),
    TriggerFlag(id: 'combat', label: 'Combate'),
    TriggerFlag(id: 'end', label: 'Fim de Turno'),
  ];

  TriggerFlag copyWith({
    String? id,
    String? label,
    bool? active,
    bool? isCustom,
  }) => TriggerFlag(
    id: id ?? this.id,
    label: label ?? this.label,
    active: active ?? this.active,
    isCustom: isCustom ?? this.isCustom,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'label': label,
    'active': active,
    'is_custom': isCustom,
  };

  factory TriggerFlag.fromJson(Map<String, dynamic> json) {
    final label = (json['label'] as String? ?? '').trim();
    final id = (json['id'] as String? ?? label.toLowerCase()).trim();
    return TriggerFlag(
      id: id.isEmpty ? 'custom' : id,
      label: label.isEmpty ? 'Trigger' : label,
      active: json['active'] == true,
      isCustom: json['is_custom'] == true,
    );
  }

  static String encodeCustomFlags(List<TriggerFlag> flags) => jsonEncode([
    for (final flag in flags)
      if (flag.isCustom) flag.copyWith(active: false).toJson(),
  ]);

  static List<TriggerFlag> mergeWithSavedCustom(String? raw) {
    final result = List<TriggerFlag>.from(defaults());
    if (raw == null || raw.trim().isEmpty) return result;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return result;
      final seen = result.map((e) => e.label.toLowerCase()).toSet();
      for (final item in decoded) {
        if (item is! Map) continue;
        final parsed = TriggerFlag.fromJson(
          item.cast<String, dynamic>(),
        ).copyWith(isCustom: true, active: false);
        if (seen.add(parsed.label.toLowerCase())) {
          result.add(parsed);
        }
      }
    } catch (_) {}
    return result;
  }
}

/// Cached metadata for reconnecting to an active non-local-host live room.
class CachedActiveRoom {
  const CachedActiveRoom({
    required this.roomCode,
    required this.serverUrl,
    this.token,
    required this.isRoomHost,
    required this.mySeatIndex,
    required this.savedAt,
  });

  static const cacheKey = 'mtg-local:active_room';
  static const maxAge = Duration(hours: 6);

  final String roomCode;
  final String serverUrl;
  final String? token;
  final bool isRoomHost;
  final int mySeatIndex;
  final DateTime savedAt;

  RoomQrPayload toPayload() => RoomQrPayload(
    serverUrl: serverUrl,
    code: roomCode,
    token: token,
  );

  bool isValidAt(DateTime now) {
    final age = now.toUtc().difference(savedAt.toUtc());
    return !age.isNegative && age <= maxAge;
  }

  Map<String, dynamic> toJson() => {
    'room_code': roomCode,
    'server_url': serverUrl,
    if (token != null && token!.isNotEmpty) 'token': token,
    'is_room_host': isRoomHost,
    'my_seat_index': mySeatIndex,
    'saved_at': savedAt.toUtc().millisecondsSinceEpoch,
  };

  static CachedActiveRoom? tryDecode(
    String? raw, {
    DateTime? now,
  }) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = decoded.cast<String, dynamic>();
      final code =
          (map['room_code'] ?? map['roomCode'])?.toString().trim().toUpperCase() ??
          '';
      final server =
          (map['server_url'] ?? map['serverUrl'])?.toString().trim() ?? '';
      if (code.isEmpty || server.isEmpty) return null;
      final rawToken = map['token']?.toString().trim();
      final token = (rawToken == null || rawToken.isEmpty) ? null : rawToken;
      final isHost = (map['is_room_host'] ?? map['isRoomHost']) == true;
      final seatRaw = map['my_seat_index'] ?? map['mySeatIndex'];
      final seatIndex = seatRaw is num ? seatRaw.toInt() : 0;
      final tsRaw = map['saved_at'] ?? map['savedAt'] ?? map['timestamp'];
      if (tsRaw is! num || tsRaw <= 0) return null;
      final savedAt = DateTime.fromMillisecondsSinceEpoch(
        tsRaw.toInt(),
        isUtc: true,
      );
      final parsed = CachedActiveRoom(
        roomCode: code,
        serverUrl: server,
        token: token,
        isRoomHost: isHost,
        mySeatIndex: seatIndex < 0 ? 0 : seatIndex,
        savedAt: savedAt,
      );
      final referenceNow = (now ?? DateTime.now()).toUtc();
      if (!parsed.isValidAt(referenceNow)) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }
}

/// Read-only view data passed into CompanionView for each table seat.
class CompanionPlayerViewData {
  const CompanionPlayerViewData({
    required this.index,
    required this.name,
    required this.life,
    required this.color,
    required this.isMonarch,
    required this.poison,
    required this.commanderTax,
    required this.energy,
    required this.maxCommanderDamage,
    this.damageDealtToSelf = 0,
    this.isClaimed = false,
    this.commanderName,
    this.commanderImageUri,
    this.commanderArtUri,
  });

  final int index;
  final String name;
  final int life;
  final Color color;
  final bool isMonarch;
  final int poison;
  final int commanderTax;
  final int energy;
  final int maxCommanderDamage;
  final int damageDealtToSelf;
  final bool isClaimed;
  final String? commanderName;
  final String? commanderImageUri;
  final String? commanderArtUri;

  bool get hasCommander =>
      commanderName != null && commanderName!.trim().isNotEmpty;
}

/// Candidate returned when searching for a commander card.
class CommanderCandidate {
  const CommanderCandidate({
    required this.name,
    this.imageUri,
    this.artUri,
    this.subtitle = '',
  });

  final String name;
  final String? imageUri;
  final String? artUri;
  final String subtitle;
}

final RegExp _scryfallUuidPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

final RegExp _scryfallImageUrlPattern = RegExp(
  r'cards\.scryfall\.io/(?:small|normal|large|png|border_crop)/(front|back)/[0-9a-f]/[0-9a-f]/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})',
  caseSensitive: false,
);

/// Extracts `image_uris['art_crop']` (or first face's `art_crop`) from a decoded Scryfall card map.
String? extractArtCropFromJsonMap(Map<dynamic, dynamic> data) {
  final directImages = data['image_uris'];
  if (directImages is Map) {
    final art = (directImages['art_crop'] as String?)?.trim();
    if (art != null && art.isNotEmpty) return art;
  }
  final faces = data['card_faces'];
  if (faces is List && faces.isNotEmpty) {
    final firstFace = faces.first;
    if (firstFace is Map) {
      final faceImages = firstFace['image_uris'];
      if (faceImages is Map) {
        final art = (faceImages['art_crop'] as String?)?.trim();
        if (art != null && art.isNotEmpty) return art;
      }
    }
  }
  return null;
}

/// Derives a Scryfall `art_crop` URI from an existing Scryfall card image URI, falling back to [imageUri].
String? deriveArtCropFromImageUri(String? imageUri) {
  final clean = imageUri?.trim();
  if (clean == null || clean.isEmpty) return null;
  final match = _scryfallImageUrlPattern.firstMatch(clean);
  if (match != null) {
    final face = match.group(1)!.toLowerCase();
    final id = match.group(2)!.toLowerCase();
    return 'https://cards.scryfall.io/art_crop/$face/${id[0]}/${id[1]}/$id.jpg';
  }
  return clean;
}

/// Resolves the best art-crop background URI for a card using [cardJson], [scryfallId], or [fallbackImageUri].
String? deriveArtCropUri(
  String? scryfallId, {
  String? cardJson,
  String? fallbackImageUri,
}) {
  if (cardJson != null && cardJson.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(cardJson);
      if (decoded is Map) {
        final art = extractArtCropFromJsonMap(decoded);
        if (art != null) return art;
      }
    } catch (_) {}
  }
  final cleanId = (scryfallId ?? '').trim().toLowerCase();
  if (_scryfallUuidPattern.hasMatch(cleanId)) {
    return 'https://cards.scryfall.io/art_crop/front/${cleanId[0]}/${cleanId[1]}/$cleanId.jpg';
  }
  final fallback = fallbackImageUri?.trim();
  if (fallback != null && fallback.isNotEmpty) {
    return fallback;
  }
  return null;
}
