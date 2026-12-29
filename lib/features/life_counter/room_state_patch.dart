/// Pure-Dart helpers for atomic partial updates (`PATCH`) on match room state.
library;

/// Thrown when an atomic `claim_seat` patch conflicts with occupied seats.
class RoomConflictException implements Exception {
  const RoomConflictException(this.message);
  final String message;

  @override
  String toString() => message;
}

Map<String, dynamic> deepCopyRoomState(Map<String, dynamic> state) =>
    _deepCopyMap(state);

Map<String, dynamic> _deepCopyMap(Map<dynamic, dynamic> source) {
  final out = <String, dynamic>{};
  for (final entry in source.entries) {
    out[entry.key.toString()] = _deepCopyValue(entry.value);
  }
  return out;
}

dynamic _deepCopyValue(dynamic value) {
  if (value is Map) return _deepCopyMap(value);
  if (value is List) return [for (final item in value) _deepCopyValue(item)];
  return value;
}

int _requireInt(dynamic value, String fieldName) {
  if (value is int) return value;
  throw FormatException("Campo '$fieldName' deve ser inteiro.");
}

void _applyIntMapDeltas(
  Map<String, dynamic> target,
  String field,
  dynamic rawDeltas,
) {
  if (rawDeltas is! Map) {
    throw FormatException("Campo '$field' deve ser um objeto.");
  }
  final existing = target[field];
  final current = existing is Map
      ? _deepCopyMap(existing)
      : <String, dynamic>{};
  for (final entry in rawDeltas.entries) {
    final key = entry.key.toString();
    final delta = _requireInt(entry.value, '$field.$key');
    final base = current[key] is int ? current[key] as int : 0;
    final next = base + delta;
    current[key] = next < 0 ? 0 : next;
  }
  target[field] = current;
}

void _applyIntMapReplace(
  Map<String, dynamic> target,
  String field,
  dynamic rawValues,
) {
  if (rawValues is! Map) {
    throw FormatException("Campo '$field' deve ser um objeto.");
  }
  final existing = target[field];
  final current = existing is Map
      ? _deepCopyMap(existing)
      : <String, dynamic>{};
  for (final entry in rawValues.entries) {
    final key = entry.key.toString();
    final val = _requireInt(entry.value, '$field.$key');
    current[key] = val < 0 ? 0 : val;
  }
  target[field] = current;
}

void _applyPlayerPatch(
  Map<String, dynamic> player,
  Map<dynamic, dynamic> patch,
  int startingLife,
) {
  if (patch.containsKey('name')) {
    final name = (patch['name']?.toString() ?? '').trim();
    if (name.isEmpty) {
      throw const FormatException('Nome do jogador não pode ser vazio.');
    }
    player['name'] = name.length > 24 ? name.substring(0, 24) : name;
  }

  if (patch.containsKey('life_delta')) {
    final delta = _requireInt(patch['life_delta'], 'life_delta');
    final cur = player['life'] is int ? player['life'] as int : startingLife;
    player['life'] = cur + delta;
  } else if (patch.containsKey('life')) {
    player['life'] = _requireInt(patch['life'], 'life');
  }

  for (final pair in const [
    ('poison', 'poison_delta'),
    ('commander_tax', 'commander_tax_delta'),
    ('energy', 'energy_delta'),
  ]) {
    final field = pair.$1;
    final deltaField = pair.$2;
    if (patch.containsKey(deltaField)) {
      final delta = _requireInt(patch[deltaField], deltaField);
      final cur = player[field] is int ? player[field] as int : 0;
      final next = cur + delta;
      player[field] = next < 0 ? 0 : next;
    } else if (patch.containsKey(field)) {
      final val = _requireInt(patch[field], field);
      player[field] = val < 0 ? 0 : val;
    }
  }

  if (patch.containsKey('has_partner')) {
    final raw = patch['has_partner'];
    if (raw is! bool) {
      throw const FormatException("Campo 'has_partner' deve ser booleano.");
    }
    player['has_partner'] = raw;
  }

  for (final field in const [
    'commander_name',
    'commander_image_uri',
    'commander_art_uri',
    'deck_name',
    'claimed_by',
  ]) {
    if (patch.containsKey(field)) {
      final raw = patch[field];
      final trimmed = raw?.toString().trim() ?? '';
      if (raw == null || trimmed.isEmpty) {
        player.remove(field);
      } else {
        player[field] =
            (field == 'deck_name' && trimmed.length > 80)
                ? trimmed.substring(0, 80)
                : trimmed;
      }
    }
  }

  if (patch.containsKey('commander_damage')) {
    _applyIntMapReplace(player, 'commander_damage', patch['commander_damage']);
  }
  if (patch.containsKey('commander_damage_delta')) {
    _applyIntMapDeltas(
      player,
      'commander_damage',
      patch['commander_damage_delta'],
    );
  }

  if (patch.containsKey('partner_damage')) {
    _applyIntMapReplace(player, 'partner_damage', patch['partner_damage']);
  }
  if (patch.containsKey('partner_damage_delta')) {
    _applyIntMapDeltas(player, 'partner_damage', patch['partner_damage_delta']);
  }

  if (patch.containsKey('mana_pool')) {
    _applyIntMapReplace(player, 'mana_pool', patch['mana_pool']);
  }
  if (patch.containsKey('mana_pool_delta')) {
    _applyIntMapDeltas(player, 'mana_pool', patch['mana_pool_delta']);
  }
}

void _applyClaimSeat(List<dynamic> rawPlayers, dynamic rawClaim) {
  if (rawClaim is! Map) {
    throw const FormatException("Campo 'claim_seat' deve ser um objeto.");
  }
  final rawClientId = (rawClaim['client_id']?.toString() ?? '').trim();
  if (rawClientId.isEmpty) {
    throw const FormatException("Campo 'claim_seat.client_id' obrigatório.");
  }
  final clientId =
      rawClientId.length > 64 ? rawClientId.substring(0, 64) : rawClientId;

  final rawName = rawClaim['name']?.toString().trim() ?? '';
  final displayName = rawName.length > 24 ? rawName.substring(0, 24) : rawName;

  final rawPref = rawClaim['preferred_index'];
  int? pref;
  if (rawClaim.containsKey('preferred_index') && rawPref != null) {
    if (rawPref is! int || rawPref < 0 || rawPref >= rawPlayers.length) {
      throw const FormatException(
        "Campo 'claim_seat.preferred_index' inválido.",
      );
    }
    pref = rawPref;
  }

  String ownerOf(dynamic seat) {
    if (seat is! Map) return '';
    return (seat['claimed_by']?.toString() ?? '').trim();
  }

  int? existingIdx;
  for (var i = 0; i < rawPlayers.length; i++) {
    if (ownerOf(rawPlayers[i]) == clientId) {
      existingIdx = i;
      break;
    }
  }

  int? targetIdx;
  if (existingIdx != null && (pref == null || pref == existingIdx)) {
    targetIdx = existingIdx;
  } else if (pref != null) {
    final owner = ownerOf(rawPlayers[pref]);
    if (owner.isNotEmpty && owner != clientId) {
      throw const RoomConflictException(
        'Esta vaga já está ocupada por outro jogador.',
      );
    }
    targetIdx = pref;
  } else {
    for (var i = 0; i < rawPlayers.length; i++) {
      if (ownerOf(rawPlayers[i]).isEmpty) {
        targetIdx = i;
        break;
      }
    }
    if (targetIdx == null) {
      throw const RoomConflictException(
        'Todas as vagas da sala já estão ocupadas.',
      );
    }
  }

  for (var i = 0; i < rawPlayers.length; i++) {
    if (i != targetIdx && ownerOf(rawPlayers[i]) == clientId) {
      final oldSeat = rawPlayers[i] is Map
          ? _deepCopyMap(rawPlayers[i] as Map)
          : <String, dynamic>{};
      oldSeat.remove('claimed_by');
      oldSeat['name'] = 'Jogador ${i + 1}';
      rawPlayers[i] = oldSeat;
    }
  }

  final targetSeat = rawPlayers[targetIdx] is Map
      ? _deepCopyMap(rawPlayers[targetIdx] as Map)
      : <String, dynamic>{};
  targetSeat['claimed_by'] = clientId;
  if (displayName.isNotEmpty) {
    targetSeat['name'] = displayName;
  } else if ((targetSeat['name']?.toString() ?? '').trim().isEmpty) {
    targetSeat['name'] = 'Jogador ${targetIdx + 1}';
  }
  rawPlayers[targetIdx] = targetSeat;
}

void _applyReleaseSeat(List<dynamic> rawPlayers, dynamic rawIndex) {
  if (rawIndex is! int || rawIndex < 0 || rawIndex >= rawPlayers.length) {
    throw const FormatException("Campo 'release_seat' inválido.");
  }
  final seat = rawPlayers[rawIndex] is Map
      ? _deepCopyMap(rawPlayers[rawIndex] as Map)
      : <String, dynamic>{};
  seat.remove('claimed_by');
  seat['name'] = 'Jogador ${rawIndex + 1}';
  rawPlayers[rawIndex] = seat;
}

/// Applies [patch] atomically onto a deep copy of [state].
Map<String, dynamic> applyRoomStatePatch(
  Map<String, dynamic> state,
  Map<String, dynamic> patch,
) {
  final nextState = deepCopyRoomState(state);
  final rawPlayers = nextState['players'];
  if (rawPlayers is! List) {
    throw const FormatException('Lista de jogadores da sala inválida.');
  }
  final startingLife =
      nextState['starting_life'] is int ? nextState['starting_life'] as int : 40;

  var applied = false;

  if (patch.containsKey('claim_seat')) {
    _applyClaimSeat(rawPlayers, patch['claim_seat']);
    applied = true;
  }

  if (patch.containsKey('release_seat')) {
    _applyReleaseSeat(rawPlayers, patch['release_seat']);
    applied = true;
  }

  if (patch.containsKey('monarch_index')) {
    final monarch = patch['monarch_index'];
    if (monarch != null) {
      if (monarch is! int || monarch < 0 || monarch >= rawPlayers.length) {
        throw const FormatException("Campo 'monarch_index' fora do intervalo.");
      }
    }
    nextState['monarch_index'] = monarch;
    applied = true;
  }

  if (patch.containsKey('starting_player')) {
    final starting = patch['starting_player'];
    if (starting != null) {
      if (starting is! int || starting < 0 || starting >= rawPlayers.length) {
        throw const FormatException(
          "Campo 'starting_player' fora do intervalo.",
        );
      }
    }
    nextState['starting_player'] = starting;
    applied = true;
  }

  if (patch.containsKey('table_event')) {
    final rawEvent = patch['table_event'];
    if (rawEvent == null) {
      nextState.remove('table_event');
    } else {
      if (rawEvent is! Map) {
        throw const FormatException("Campo 'table_event' deve ser um objeto.");
      }
      final seq = _requireInt(rawEvent['seq'], 'table_event.seq');
      final kind = (rawEvent['kind']?.toString() ?? '').trim();
      final label = (rawEvent['label']?.toString() ?? '').trim();
      final by = (rawEvent['by']?.toString() ?? '').trim();
      if (seq < 0 || kind.isEmpty || label.isEmpty) {
        throw const FormatException("Campo 'table_event' inválido.");
      }
      nextState['table_event'] = <String, dynamic>{
        'seq': seq,
        'kind': kind,
        'label': label.length > 120 ? label.substring(0, 120) : label,
        if (by.isNotEmpty) 'by': by.length > 24 ? by.substring(0, 24) : by,
      };
    }
    applied = true;
  }

  if (patch.containsKey('sound_event')) {
    final rawEvent = patch['sound_event'];
    if (rawEvent == null) {
      nextState.remove('sound_event');
    } else {
      if (rawEvent is! Map) {
        throw const FormatException("Campo 'sound_event' deve ser um objeto.");
      }
      final id = (rawEvent['id']?.toString() ?? '').trim();
      final seq = _requireInt(rawEvent['seq'], 'sound_event.seq');
      final by = (rawEvent['by']?.toString() ?? '').trim();
      if (id.isEmpty || seq < 0) {
        throw const FormatException("Campo 'sound_event' inválido.");
      }
      nextState['sound_event'] = <String, dynamic>{
        'id': id,
        'seq': seq,
        if (by.isNotEmpty) 'by': by.length > 24 ? by.substring(0, 24) : by,
      };
    }
    applied = true;
  }

  if (patch.containsKey('reported_match')) {
    final rawMatch = patch['reported_match'];
    if (rawMatch == null) {
      nextState.remove('reported_match');
    } else {
      if (rawMatch is! Map) {
        throw const FormatException(
          "Campo 'reported_match' deve ser um objeto.",
        );
      }
      final playedAt = rawMatch['played_at'];
      if (playedAt is! int || playedAt <= 0) {
        throw const FormatException(
          "Campo 'reported_match.played_at' inválido.",
        );
      }
      nextState['reported_match'] = _deepCopyMap(rawMatch);
    }
    applied = true;
  }

  if (patch.containsKey('player_index') || patch.containsKey('player_patch')) {
    final idx = patch['player_index'];
    final playerPatch = patch['player_patch'];
    if (idx is! int || idx < 0 || idx >= rawPlayers.length) {
      throw const FormatException("Campo 'player_index' inválido.");
    }
    if (playerPatch is! Map) {
      throw const FormatException("Campo 'player_patch' inválido.");
    }
    final targetPlayer = rawPlayers[idx] is Map
        ? _deepCopyMap(rawPlayers[idx] as Map)
        : <String, dynamic>{};
    _applyPlayerPatch(targetPlayer, playerPatch, startingLife);
    rawPlayers[idx] = targetPlayer;
    applied = true;
  }

  if (patch.containsKey('players')) {
    final playersPatch = patch['players'];
    if (playersPatch is! Map) {
      throw const FormatException(
        "Campo 'players' em PATCH deve mapear índice para patch.",
      );
    }
    for (final entry in playersPatch.entries) {
      final idx = int.tryParse(entry.key.toString());
      if (idx == null || idx < 0 || idx >= rawPlayers.length) {
        throw FormatException("Índice de jogador inválido: '${entry.key}'.");
      }
      final playerPatch = entry.value;
      if (playerPatch is! Map) {
        throw FormatException(
          "Patch do jogador '${entry.key}' deve ser um objeto.",
        );
      }
      final targetPlayer = rawPlayers[idx] is Map
          ? _deepCopyMap(rawPlayers[idx] as Map)
          : <String, dynamic>{};
      _applyPlayerPatch(targetPlayer, playerPatch, startingLife);
      rawPlayers[idx] = targetPlayer;
      applied = true;
    }
  }

  if (!applied) {
    throw const FormatException(
      'Nenhuma alteração parcial válida informada no PATCH.',
    );
  }

  return nextState;
}
