import 'dart:convert';

import '../data/api_cache.dart';
import '../data/collection_store.dart';
import 'collection_card.dart';
import 'deck.dart';
import 'match_record.dart';
import 'trade_models.dart';

const achievementsCacheKey = 'mtg-local:achievements';
const _tradeBinderCacheKey = 'mtg-local:trade_binder';

/// Metadata for an unlockable MTG Vault achievement.
class AchievementDefinition {
  const AchievementDefinition({
    required this.id,
    required this.title,
    required this.description,
    required this.medalAsset,
    required this.soundAsset,
    this.secret = false,
    this.category = 'Mesa',
    this.iconCodePoint,
  });

  final String id;
  final String title;
  final String description;
  final String medalAsset;
  final String soundAsset;
  final bool secret;
  final String category;
  final int? iconCodePoint;
}

/// Registry of all achievements supported by MTG Vault.
abstract final class AchievementCatalog {
  static const pakalId = 'pakal';
  static const _fallbackMedal = 'assets/icons/achievements/pakal_medal.png';
  static const _fallbackSound = 'audio/pakal.wav';

  static const pakal = AchievementDefinition(
    id: pakalId,
    title: 'PAKAL!!!',
    description:
        'Vença uma partida com Anim Pakal, Thousandth Moon como comandante.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    secret: true,
    category: 'Mesa',
  );

  static const commanderLethal = AchievementDefinition(
    id: 'commander_lethal',
    title: 'Golpe de General',
    description: 'Vença uma partida causando dano letal de comandante.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf016b,
  );

  static const comboArchitect = AchievementDefinition(
    id: 'combo_architect',
    title: 'Engenheiro de Combo',
    description: 'Vença uma partida finalizando com um combo.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf5ca,
  );

  static const alternateReality = AchievementDefinition(
    id: 'alternate_reality',
    title: 'Condição Alternativa',
    description: 'Vença uma partida por condição alternativa de vitória.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf596,
  );

  static const blitzWin = AchievementDefinition(
    id: 'blitz_win',
    title: 'Vitória Relâmpago',
    description: 'Vença uma partida em até 20 minutos.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf023c,
  );

  static const marathonPod = AchievementDefinition(
    id: 'marathon_pod',
    title: 'Maratona da Mesa',
    description: 'Participe de uma partida épica com 90 minutos ou mais.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf7fc,
  );

  static const veteran10Matches = AchievementDefinition(
    id: 'veteran_10_matches',
    title: 'Veterano do Pod',
    description: 'Registre 10 ou mais partidas no histórico.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf8bf,
  );

  static const winStreak3 = AchievementDefinition(
    id: 'win_streak_3',
    title: 'Trinca Implacável',
    description: 'Conquiste 3 vitórias seguidas no histórico cronológico.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Mesa',
    iconCodePoint: 0xf86b,
  );

  static const collector100 = AchievementDefinition(
    id: 'collector_100',
    title: 'Primeira Centena',
    description: 'Alcance 100 ou mais cartas na sua coleção.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Coleção',
    iconCodePoint: 0xf656,
  );

  static const collector1000 = AchievementDefinition(
    id: 'collector_1000',
    title: 'Cofre de Planeswalker',
    description: 'Alcance 1.000 ou mais cartas na sua coleção.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Coleção',
    iconCodePoint: 0xf0306,
  );

  static const foilHunter = AchievementDefinition(
    id: 'foil_hunter',
    title: 'Caçador de Brilho',
    description: 'Tenha pelo menos 1 carta foil ou etched na coleção.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Coleção',
    iconCodePoint: 0xf598,
  );

  static const multiverseFolders = AchievementDefinition(
    id: 'multiverse_folders',
    title: 'Curador de Pastas',
    description: 'Organize cartas em 3 ou mais pastas nomeadas da coleção.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Coleção',
    iconCodePoint: 0xf780,
  );

  static const firstCommanderDeck = AchievementDefinition(
    id: 'first_commander_deck',
    title: 'Arquiteto de 100 Cartas',
    description: 'Monte um deck Commander com 100 ou mais cartas ativas.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Deckbuilding',
    iconCodePoint: 0xf01e8,
  );

  static const completeDeckOwned = AchievementDefinition(
    id: 'complete_deck_owned',
    title: '100% Físico',
    description:
        'Tenha um deck com 60 ou mais cartas ativas 100% presente na coleção.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Deckbuilding',
    iconCodePoint: 0xf026e,
  );

  static const binderPublished = AchievementDefinition(
    id: 'binder_published',
    title: 'Vitrine Aberta',
    description:
        'Cadastre pelo menos 1 carta no Have ou Want do fichário de trocas.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Comunidade',
    iconCodePoint: 0xf01e1,
  );

  static const highRollerBinder = AchievementDefinition(
    id: 'high_roller_binder',
    title: 'Negociador de Elite',
    description: 'Tenha 5+ itens no Have e 3+ itens no Want para troca.',
    medalAsset: _fallbackMedal,
    soundAsset: _fallbackSound,
    category: 'Comunidade',
    iconCodePoint: 0xf03c0,
  );

  static const List<AchievementDefinition> all = [
    pakal,
    commanderLethal,
    comboArchitect,
    alternateReality,
    blitzWin,
    marathonPod,
    veteran10Matches,
    winStreak3,
    collector100,
    collector1000,
    foilHunter,
    multiverseFolders,
    firstCommanderDeck,
    completeDeckOwned,
    binderPublished,
    highRollerBinder,
  ];

  static AchievementDefinition? byId(String id) {
    for (final item in all) {
      if (item.id == id) return item;
    }
    return null;
  }
}

bool _isAnimPakalCommanderName(String? raw) {
  final clean = (raw ?? '').trim().toLowerCase();
  if (clean.isEmpty) return false;
  return clean.contains('anim pakal');
}

/// Checks which achievements are earned by saving [match] (with optional linked [deck] / [deckCards]).
List<AchievementDefinition> checkMatchAchievements(
  MatchRecord match, {
  Deck? deck,
  List<DeckCard>? deckCards,
}) {
  final earned = <AchievementDefinition>[];

  if (match.durationSeconds >= 5400) {
    earned.add(AchievementCatalog.marathonPod);
  }

  if (match.winType == WinType.draw) {
    return earned;
  }

  final winners = match.participants
      .where((p) => p.isWinner)
      .toList(growable: false);
  final hasSelf = match.participants.any((p) => p.isSelf);
  final selfWon = hasSelf
      ? winners.any((w) => w.isSelf)
      : (winners.isNotEmpty || match.winnerName.trim().isNotEmpty);

  final winnerCommanderMatches = winners.any(
    (w) => _isAnimPakalCommanderName(w.commander),
  );

  final linkedDeckHasAnimPakalCommander = (deckCards ?? const <DeckCard>[])
      .any(
        (c) =>
            c.zone == DeckZone.commander && _isAnimPakalCommanderName(c.name),
      );

  var linkedDeckMatchesWinner = false;
  if (linkedDeckHasAnimPakalCommander) {
    if (winners.isEmpty) {
      linkedDeckMatchesWinner = match.winnerName.trim().isNotEmpty;
    } else {
      final deckNameLower = deck?.name.trim().toLowerCase() ?? '';
      linkedDeckMatchesWinner = winners.any((w) {
        if (w.isSelf || !hasSelf) return true;
        return deckNameLower.isNotEmpty &&
            w.deckName.trim().toLowerCase() == deckNameLower;
      });
    }
  }

  if (winnerCommanderMatches || linkedDeckMatchesWinner) {
    earned.add(AchievementCatalog.pakal);
  }

  if (selfWon) {
    if (match.winType == WinType.commanderDamage) {
      earned.add(AchievementCatalog.commanderLethal);
    }
    if (match.winType == WinType.combo) {
      earned.add(AchievementCatalog.comboArchitect);
    }
    if (match.winType == WinType.alternative) {
      earned.add(AchievementCatalog.alternateReality);
    }
    if (match.durationSeconds > 0 && match.durationSeconds <= 1200) {
      earned.add(AchievementCatalog.blitzWin);
    }
  }

  return earned;
}

/// Evaluates cumulative progress across collection, decks, matches and trade binder,
/// unlocking any newly reached achievements in [store].
Future<List<AchievementDefinition>> syncProgressAchievements(
  CollectionStore store,
) async {
  final alreadyUnlocked = await store.loadUnlockedAchievements();
  final totalQuantity = await store.totalQuantity();
  final cards = await store.list();
  final collections = await store.collections();
  final decks = await store.decks();
  final matches = await store.matches();
  final binderEntry = await store.readCache(_tradeBinderCacheKey);

  final ownedByName = <String, int>{};
  var hasFoil = false;
  for (final c in cards) {
    if (c.quantity <= 0) continue;
    final key = c.name.trim().toLowerCase();
    ownedByName[key] = (ownedByName[key] ?? 0) + c.quantity;
    if (c.finish == CardFinish.foil || c.finish == CardFinish.etched) {
      hasFoil = true;
    }
  }

  var hasCommander100 = false;
  var hasCompleteDeckOwned = false;
  for (final deck in decks) {
    if (deck.id == null) continue;
    final dCards = await store.deckCards(deck.id!);
    final active = dCards.where(
      (c) => c.zone == DeckZone.commander || c.zone == DeckZone.mainboard,
    );
    final activeCount = active.fold<int>(0, (s, c) => s + c.quantity);
    if (deck.format == DeckFormat.commander && activeCount >= 100) {
      hasCommander100 = true;
    }
    if (activeCount >= 60 && !hasCompleteDeckOwned) {
      final required = <String, int>{};
      for (final c in active) {
        if (c.quantity <= 0) continue;
        final key = c.name.trim().toLowerCase();
        required[key] = (required[key] ?? 0) + c.quantity;
      }
      if (required.isNotEmpty &&
          required.entries.every((e) => (ownedByName[e.key] ?? 0) >= e.value)) {
        hasCompleteDeckOwned = true;
      }
    }
  }

  final chronological = List<MatchRecord>.of(matches)
    ..sort((a, b) => a.playedAt.compareTo(b.playedAt));
  var currentStreak = 0;
  var bestStreak = 0;
  for (final m in chronological) {
    final won =
        m.winType != WinType.draw &&
        m.participants.any((p) => p.isSelf && p.isWinner);
    if (won) {
      currentStreak += 1;
      if (currentStreak > bestStreak) bestStreak = currentStreak;
    } else {
      currentStreak = 0;
    }
  }

  var haveCount = 0;
  var wantCount = 0;
  if (binderEntry != null && binderEntry.body.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(binderEntry.body);
      if (decoded is Map<String, dynamic>) {
        final binder = TradeBinder.fromJson(decoded);
        haveCount = binder.have.length;
        wantCount = binder.want.length;
      }
    } catch (_) {}
  }

  final eligible = <AchievementDefinition>[
    if (matches.length >= 10) AchievementCatalog.veteran10Matches,
    if (bestStreak >= 3) AchievementCatalog.winStreak3,
    if (totalQuantity >= 100) AchievementCatalog.collector100,
    if (totalQuantity >= 1000) AchievementCatalog.collector1000,
    if (hasFoil) AchievementCatalog.foilHunter,
    if (collections.length >= 3) AchievementCatalog.multiverseFolders,
    if (hasCommander100) AchievementCatalog.firstCommanderDeck,
    if (hasCompleteDeckOwned) AchievementCatalog.completeDeckOwned,
    if (haveCount >= 1 || wantCount >= 1) AchievementCatalog.binderPublished,
    if (haveCount >= 5 && wantCount >= 3) AchievementCatalog.highRollerBinder,
  ];

  final newlyUnlocked = <AchievementDefinition>[];
  for (final achievement in eligible) {
    if (alreadyUnlocked.containsKey(achievement.id)) continue;
    final unlockedNow = await store.unlockAchievement(achievement.id);
    if (unlockedNow) {
      newlyUnlocked.add(achievement);
    }
  }
  return newlyUnlocked;
}

/// Decodes unlocked achievements from a cached [CacheEntry].
Map<String, DateTime> decodeUnlockedAchievementsEntry(CacheEntry? entry) {
  final out = <String, DateTime>{};
  if (entry != null && entry.body.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(entry.body);
      if (decoded is Map) {
        for (final item in decoded.entries) {
          final id = item.key.toString().trim();
          if (id.isEmpty) continue;
          final rawTs = item.value;
          DateTime? unlockedAt;
          if (rawTs is int) {
            unlockedAt = DateTime.fromMillisecondsSinceEpoch(
              rawTs,
              isUtc: true,
            );
          } else if (rawTs is num) {
            unlockedAt = DateTime.fromMillisecondsSinceEpoch(
              rawTs.toInt(),
              isUtc: true,
            );
          } else if (rawTs is String) {
            unlockedAt = DateTime.tryParse(rawTs)?.toUtc();
          }
          out[id] = unlockedAt ?? DateTime.now().toUtc();
        }
      }
    } catch (_) {}
  }
  return out;
}

/// Persistence helpers for unlocked achievements stored in [CollectionStore] cache (`mtg-local:achievements`).
extension AchievementsStore on ApiCache {
  Future<Map<String, DateTime>> loadUnlockedAchievements() async {
    final entry = await readCache(achievementsCacheKey);
    return decodeUnlockedAchievementsEntry(entry);
  }

  /// Marks achievement [id] as unlocked. Returns `true` if newly unlocked, `false` if already unlocked.
  Future<bool> unlockAchievement(String id, {DateTime? unlockedAt}) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return false;
    final current = await loadUnlockedAchievements();
    if (current.containsKey(cleanId)) {
      return false;
    }
    final when = (unlockedAt ?? DateTime.now()).toUtc();
    current[cleanId] = when;
    final encoded = jsonEncode({
      for (final entry in current.entries)
        entry.key: entry.value.toUtc().millisecondsSinceEpoch,
    });
    await writeCache(
      achievementsCacheKey,
      CacheEntry(encoded, DateTime.utc(2099)),
    );
    return true;
  }

  Future<bool> isUnlocked(String id) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return false;
    final current = await loadUnlockedAchievements();
    return current.containsKey(cleanId);
  }
}
