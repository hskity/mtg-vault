import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'deck.dart';

enum WinType {
  combat('Combate'),
  commanderDamage('Dano de Comandante'),
  combo('Combo'),
  alternative('Alternativo'),
  draw('Empate'),
  concession('Concessão');

  const WinType(this.label);
  final String label;
}

class MatchParticipant {
  const MatchParticipant({
    required this.name,
    this.commander = '',
    this.deckName = '',
    this.isWinner = false,
    this.isSelf = false,
  });

  final String name;
  final String commander;
  final String deckName;
  final bool isWinner;
  final bool isSelf;

  MatchParticipant copyWith({
    String? name,
    String? commander,
    String? deckName,
    bool? isWinner,
    bool? isSelf,
  }) => MatchParticipant(
    name: name ?? this.name,
    commander: commander ?? this.commander,
    deckName: deckName ?? this.deckName,
    isWinner: isWinner ?? this.isWinner,
    isSelf: isSelf ?? this.isSelf,
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'commander': commander,
    'deck_name': deckName,
    'is_winner': isWinner,
    'is_self': isSelf,
  };

  factory MatchParticipant.fromJson(Map<String, dynamic> json) =>
      MatchParticipant(
        name: json['name'] as String? ?? '',
        commander: json['commander'] as String? ?? '',
        deckName: json['deck_name'] as String? ?? '',
        isWinner: json['is_winner'] as bool? ?? false,
        isSelf: json['is_self'] as bool? ?? false,
      );
}

class DeckRevisionDiff {
  const DeckRevisionDiff({required this.added, required this.removed});
  final List<String> added;
  final List<String> removed;
  bool get isEmpty => added.isEmpty && removed.isEmpty;
}

class DeckRevision {
  const DeckRevision({
    this.id,
    this.deckId,
    required this.deckName,
    required this.format,
    required this.deckHash,
    required this.cardsText,
    required this.createdAt,
  });

  final int? id;
  final int? deckId;
  final String deckName;
  final DeckFormat format;
  final String deckHash;
  final String cardsText;
  final DateTime createdAt;

  static String compactCardsText(List<DeckCard> cards) {
    final active = cards
        .where((c) => c.zone == DeckZone.commander || c.zone == DeckZone.mainboard)
        .toList()
      ..sort((a, b) {
        final z = a.zone.index.compareTo(b.zone.index);
        return z != 0 ? z : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return active
        .map(
          (c) =>
              '${c.quantity} ${c.name}${c.zone == DeckZone.commander ? ' [Commander]' : ' [${c.primaryCategory}]'}',
        )
        .join('\n');
  }

  static String computeHash(String compactText) {
    final digest = sha256.convert(utf8.encode(compactText.trim()));
    return digest.toString().substring(0, 16);
  }

  static DeckRevisionDiff diff(String baseText, String targetText) {
    Map<String, int> parseCounts(String text) {
      final map = <String, int>{};
      for (final raw in text.split('\n')) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        final m = RegExp(r'^(\d+)\s+(.+?)(?:\s+\[[^\]]+\])?$').firstMatch(line);
        if (m == null) continue;
        final qty = int.tryParse(m.group(1)!) ?? 1;
        final name = m.group(2)!.trim();
        map[name] = (map[name] ?? 0) + qty;
      }
      return map;
    }

    final a = parseCounts(baseText);
    final b = parseCounts(targetText);
    final allNames = {...a.keys, ...b.keys}.toList()..sort();
    final added = <String>[];
    final removed = <String>[];
    for (final name in allNames) {
      final delta = (b[name] ?? 0) - (a[name] ?? 0);
      if (delta > 0) added.add('+$delta $name');
      if (delta < 0) removed.add('$delta $name');
    }
    return DeckRevisionDiff(added: added, removed: removed);
  }

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'deck_id': deckId,
    'deck_name': deckName,
    'format': format.name,
    'deck_hash': deckHash,
    'cards_text': cardsText,
    'created_at': createdAt.toUtc().millisecondsSinceEpoch,
  };

  factory DeckRevision.fromRow(Map<String, Object?> row) => DeckRevision(
    id: row['id'] as int,
    deckId: row['deck_id'] as int?,
    deckName: row['deck_name'] as String,
    format: DeckFormat.values.firstWhere(
      (f) => f.name == row['format'],
      orElse: () => DeckFormat.commander,
    ),
    deckHash: row['deck_hash'] as String,
    cardsText: row['cards_text'] as String,
    createdAt: DateTime.fromMillisecondsSinceEpoch(
      row['created_at'] as int,
      isUtc: true,
    ),
  );
}

class MatchRecord {
  const MatchRecord({
    this.id,
    this.deckId,
    this.revisionId,
    required this.playedAt,
    this.durationSeconds = 0,
    this.winnerName = '',
    this.winType = WinType.combat,
    this.playerCount = 4,
    this.participants = const [],
    this.notes = '',
    required this.updatedAt,
  });

  final int? id;
  final int? deckId;
  final int? revisionId;
  final DateTime playedAt;
  final int durationSeconds;
  final String winnerName;
  final WinType winType;
  final int playerCount;
  final List<MatchParticipant> participants;
  final String notes;
  final DateTime updatedAt;

  MatchRecord copyWith({
    int? id,
    int? deckId,
    int? revisionId,
    DateTime? playedAt,
    int? durationSeconds,
    String? winnerName,
    WinType? winType,
    int? playerCount,
    List<MatchParticipant>? participants,
    String? notes,
    DateTime? updatedAt,
  }) => MatchRecord(
    id: id ?? this.id,
    deckId: deckId ?? this.deckId,
    revisionId: revisionId ?? this.revisionId,
    playedAt: playedAt ?? this.playedAt,
    durationSeconds: durationSeconds ?? this.durationSeconds,
    winnerName: winnerName ?? this.winnerName,
    winType: winType ?? this.winType,
    playerCount: playerCount ?? this.playerCount,
    participants: participants ?? this.participants,
    notes: notes ?? this.notes,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toRow() => {
    if (id != null) 'id': id,
    'deck_id': deckId,
    'revision_id': revisionId,
    'played_at': playedAt.toUtc().millisecondsSinceEpoch,
    'duration_seconds': durationSeconds,
    'winner_name': winnerName,
    'win_type': winType.name,
    'player_count': playerCount,
    'participants': jsonEncode([for (final p in participants) p.toJson()]),
    'notes': notes,
    'updated_at': updatedAt.toUtc().millisecondsSinceEpoch,
  };

  Map<String, dynamic> toJson() => {
    'played_at': playedAt.toUtc().millisecondsSinceEpoch,
    'duration_seconds': durationSeconds,
    'winner_name': winnerName,
    'win_type': winType.name,
    'player_count': playerCount,
    'participants': [for (final p in participants) p.toJson()],
    'notes': notes,
    'updated_at': updatedAt.toUtc().millisecondsSinceEpoch,
  };

  factory MatchRecord.fromJson(Map<String, dynamic> json) {
    final playedAtMs = (json['played_at'] as num?)?.toInt() ?? 0;
    final updatedAtMs = (json['updated_at'] as num?)?.toInt() ?? playedAtMs;
    final rawParticipants = json['participants'] as List? ?? const [];
    final parsedParticipants = [
      for (final item in rawParticipants.whereType<Map>())
        MatchParticipant.fromJson(item.cast<String, dynamic>()),
    ];
    return MatchRecord(
      playedAt: DateTime.fromMillisecondsSinceEpoch(playedAtMs, isUtc: true),
      durationSeconds: (json['duration_seconds'] as num?)?.toInt() ?? 0,
      winnerName: (json['winner_name'] as String? ?? '').trim(),
      winType: WinType.values.firstWhere(
        (w) => w.name == (json['win_type'] as String? ?? ''),
        orElse: () => WinType.combat,
      ),
      playerCount:
          (json['player_count'] as num?)?.toInt() ??
          (parsedParticipants.isNotEmpty ? parsedParticipants.length : 4),
      participants: parsedParticipants,
      notes: (json['notes'] as String? ?? '').trim(),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAtMs, isUtc: true),
    );
  }

  factory MatchRecord.fromRow(Map<String, Object?> row) {
    var parsedParticipants = const <MatchParticipant>[];
    final raw = row['participants'];
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          parsedParticipants = decoded
              .whereType<Map>()
              .map((m) => MatchParticipant.fromJson(m.cast<String, dynamic>()))
              .toList(growable: false);
        }
      } catch (_) {}
    }
    return MatchRecord(
      id: row['id'] as int,
      deckId: row['deck_id'] as int?,
      revisionId: row['revision_id'] as int?,
      playedAt: DateTime.fromMillisecondsSinceEpoch(
        row['played_at'] as int,
        isUtc: true,
      ),
      durationSeconds: row['duration_seconds'] as int? ?? 0,
      winnerName: row['winner_name'] as String? ?? '',
      winType: WinType.values.firstWhere(
        (w) => w.name == row['win_type'],
        orElse: () => WinType.combat,
      ),
      playerCount: row['player_count'] as int? ?? 4,
      participants: parsedParticipants,
      notes: row['notes'] as String? ?? '',
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int,
        isUtc: true,
      ),
    );
  }
}
