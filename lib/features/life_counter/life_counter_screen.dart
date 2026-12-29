import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/achievement_audio.dart';
import '../../core/app_theme.dart';
import '../../data/api_cache.dart';
import '../../data/collection_store.dart';
import '../../data/local_catalog.dart';
import '../../data/scryfall_client.dart';
import '../../data/sync_client.dart';
import '../../domain/achievements.dart';
import '../../domain/card_print.dart';
import '../../domain/deck.dart';
import '../../domain/match_record.dart';
import '../../recognition/screen_awake.dart';
import 'companion_models.dart';
import 'companion_view.dart';
import 'local_room_host.dart';
import 'room_qr_scanner_screen.dart';
import 'room_state_patch.dart';
import 'web_room_url.dart';

export 'companion_models.dart' show deriveArtCropUri;

enum TableLayoutMode {
  opposed('Frente a frente (180°)'),
  sameSide('Todos para baixo (0°)'),
  allTop('Todos para cima (180°)'),
  allLeft('Todos para a esquerda (270°)'),
  allRight('Todos para a direita (90°)'),
  aroundTable('Mesa redonda (laterais)');

  const TableLayoutMode(this.label);
  final String label;
}

class LifeCounterScreen extends StatefulWidget {
  const LifeCounterScreen({
    super.key,
    this.store,
    this.api,
    this.syncHttpClient,
    this.localRoomHostFactory,
    this.initialRoomPayload,
  });
  final CollectionStore? store;
  final ScryfallClient? api;
  final http.Client? syncHttpClient;
  final LocalMatchRoomHost Function()? localRoomHostFactory;
  final RoomQrPayload? initialRoomPayload;

  @override
  State<LifeCounterScreen> createState() => _LifeCounterScreenState();
}

class _LifeCounterScreenState extends State<LifeCounterScreen>
    with WidgetsBindingObserver {
  static const _hotkeysCacheKey = 'mtg-local:life_counter:hotkeys';
  static const _triggerFlagsCacheKey = 'mtg-local:life_counter:trigger_flags';
  static const _pinnedAchievementCacheKey =
      'mtg-local:life_counter:pinned_achievement';
  static const _guestNameCacheKey = 'mtg-local:guest_name';
  static const _clientIdCacheKey = 'mtg-local:client_id';
  static const _playerColors = [
    Color(0xFF1F4E5F),
    Color(0xFF5C2B29),
    Color(0xFF2D4F2E),
    Color(0xFF4A355C),
    Color(0xFF5C4B24),
    Color(0xFF2B3E5C),
  ];

  int _playerCount = 4;
  int _startingLife = 40;
  TableLayoutMode _layoutMode = TableLayoutMode.aroundTable;
  String? _myClientId;
  String? _guestName;
  int? _monarchIndex;
  int? _startingPlayer;
  int? _rouletteIndex;
  bool _rollingFirst = false;
  bool _promptedEnd = false;
  DateTime _matchStartedAt = DateTime.now().toUtc();
  List<_PlayerState> _players = const [];
  final _random = Random();
  String? _roomCode;
  String? _roomServerUrl;
  String? _roomToken;
  bool _isLocalHost = false;
  bool _isRoomHost = false;
  LocalMatchRoomHost? _localRoomHost;
  int _roomVersion = 0;
  Timer? _roomPollTimer;
  Timer? _roomSseReconnectTimer;
  Timer? _roomPushDebounce;
  Timer? _roomPushRetryTimer;
  StreamSubscription<MatchRoomSnapshot>? _roomSseSub;
  bool _sseConnected = false;
  bool _roomSupportsSse = true;
  bool _roomSupportsPatch = true;
  bool _applyingRemote = false;
  bool _roomPollInFlight = false;
  bool _roomPushInFlight = false;
  int _roomPushRetryCount = 0;
  bool _roomLastSyncFailed = false;
  int _sseReconnectAttempts = 0;
  MatchRoomSnapshot? _deferredRemoteSnap;
  final _PendingRoomChanges _pendingRoomChanges = _PendingRoomChanges();
  int _localMutationSeq = 0;
  http.Client? _ownedSyncClient;
  SyncClient? _cachedSyncClient;
  int _mySeatIndex = 0;
  int? _focusedPlayerIndex;
  int? _peekingPlayerIndex;
  bool _focusedMultiplayerView = false;
  bool _pakalUnlocked = false;
  Set<String> _unlockedAchievementIds = const {};
  String? _pinnedAchievementId;
  Map<String, dynamic>? _roomSoundEvent;
  int? _lastHandledSoundSeq;
  Map<String, dynamic>? _roomTableEvent;
  int? _lastHandledTableEventSeq;
  final List<_MatchLogEntry> _matchEventsLog = [];
  Map<String, dynamic>? _reportedMatch;
  int? _lastImportedMatchAt;
  String _matchNotes = '';
  List<CompanionHotkey> _hotkeys = List<CompanionHotkey>.from(
    CompanionHotkey.defaults,
  );
  List<TriggerFlag> _triggerFlags = List<TriggerFlag>.from(
    TriggerFlag.defaults(),
  );
  ScryfallClient? _ownedApi;
  LocalCatalog? _localCatalog;
  bool _catalogAttempted = false;
  final Map<int, int> _customRotations = {};
  final Map<int, int> _linkedDeckByPlayer = {};
  final Map<int, String> _linkedDeckNameByPlayer = {};
  final Set<int> _explicitNoDeckPlayers = {};
  Future<void>? _companionPrefsFuture;
  bool _companionPrefsLoaded = false;
  bool _clientIdPersisted = false;
  String? _persistedGuestName;
  SyncSession? _prefetchedSession;
  bool _prefetchedSessionLoaded = false;
  CachedActiveRoom? _cachedActiveRoomOnBoot;
  CachedActiveRoom? _pendingReconnectRoom;
  bool _reconnectBusy = false;
  bool _reconnectDismissed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resetGame();
    _companionPrefsFuture = _loadCompanionPrefs();
    ScreenAwake.setEnabled(true);
    final initialRoom = widget.initialRoomPayload;
    if (initialRoom != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_joinRoomFromPayload(initialRoom));
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(ScreenAwake.setEnabled(true));
      if (_roomCode != null && _roomServerUrl != null) {
        _sseReconnectAttempts = 0;
        if (!_pendingRoomChanges.isEmpty && !_roomPushInFlight) {
          _roomPushRetryTimer?.cancel();
          _roomPushRetryTimer = null;
          _roomPushDebounce?.cancel();
          _roomPushDebounce = null;
          unawaited(_flushRoomPush());
        }
        if (!_sseConnected && _roomSupportsSse) {
          _startRoomSse();
        }
        unawaited(_pollRoomOnce());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _rollingFirst = false;
    _roomPollTimer?.cancel();
    _roomSseReconnectTimer?.cancel();
    _roomPushDebounce?.cancel();
    _roomPushRetryTimer?.cancel();
    unawaited(_roomSseSub?.cancel());
    _roomSseSub = null;
    final host = _localRoomHost;
    _localRoomHost = null;
    if (host != null) {
      unawaited(host.stop());
    }
    for (final p in _players) {
      p.deltaTimer?.cancel();
    }
    _ownedApi?.close();
    _ownedSyncClient?.close();
    ScreenAwake.setEnabled(false);
    super.dispose();
  }

  Future<void> _loadCompanionPrefs() async {
    final store = widget.store;
    if (store == null) return;
    try {
      final entries = await CollectionStore.readCacheBatch(store, const [
        _hotkeysCacheKey,
        _triggerFlagsCacheKey,
        achievementsCacheKey,
        _pinnedAchievementCacheKey,
        _clientIdCacheKey,
        _guestNameCacheKey,
        SyncClient.sessionCacheKey,
        CachedActiveRoom.cacheKey,
      ]);
      final hotkeysEntry = entries[_hotkeysCacheKey];
      final flagsEntry = entries[_triggerFlagsCacheKey];
      final unlockedIds = decodeUnlockedAchievementsEntry(
        entries[achievementsCacheKey],
      ).keys.toSet();
      final pakalUnlocked = unlockedIds.contains(AchievementCatalog.pakalId);
      final cachedPinned = entries[_pinnedAchievementCacheKey]?.body.trim();
      final pinnedId =
          (cachedPinned != null &&
              cachedPinned.isNotEmpty &&
              unlockedIds.contains(cachedPinned))
          ? cachedPinned
          : (pakalUnlocked ? AchievementCatalog.pakalId : null);
      final cachedClientId = entries[_clientIdCacheKey]?.body.trim() ?? '';
      final cachedGuest = entries[_guestNameCacheKey]?.body.trim() ?? '';
      final prefetchedSession = SyncClient.parseSessionEntry(
        entries[SyncClient.sessionCacheKey],
      );
      final cachedActiveRoom = CachedActiveRoom.tryDecode(
        entries[CachedActiveRoom.cacheKey]?.body,
      );
      if (!mounted) return;
      setState(() {
        if (hotkeysEntry != null && hotkeysEntry.body.isNotEmpty) {
          _hotkeys = CompanionHotkey.decodeList(hotkeysEntry.body);
        }
        if (flagsEntry != null && flagsEntry.body.isNotEmpty) {
          _triggerFlags = TriggerFlag.mergeWithSavedCustom(flagsEntry.body);
        }
        _pakalUnlocked = pakalUnlocked;
        _unlockedAchievementIds = unlockedIds;
        _pinnedAchievementId = pinnedId;
        if ((_myClientId == null || _myClientId!.isEmpty) &&
            cachedClientId.isNotEmpty) {
          _myClientId = cachedClientId;
          _clientIdPersisted = true;
        }
        if ((_guestName == null || _guestName!.isEmpty) &&
            cachedGuest.isNotEmpty) {
          _guestName = cachedGuest;
          _persistedGuestName = cachedGuest;
        }
        _prefetchedSession = prefetchedSession;
        _prefetchedSessionLoaded = true;
        _cachedActiveRoomOnBoot = cachedActiveRoom;
        if (_roomCode == null &&
            widget.initialRoomPayload == null &&
            cachedActiveRoom != null) {
          _pendingReconnectRoom = cachedActiveRoom;
        }
        _companionPrefsLoaded = true;
      });
      if (kIsWeb &&
          widget.initialRoomPayload == null &&
          _roomCode == null &&
          cachedActiveRoom != null &&
          !_reconnectDismissed) {
        unawaited(_reconnectFromCache(cachedActiveRoom));
      }
    } catch (_) {}
  }

  String _generateRandomClientId() {
    final secure = Random.secure();
    final bytes = List<int>.generate(12, (_) => secure.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return 'guest_$hex';
  }

  Future<void> _persistClientId(CollectionStore store, String clientId) async {
    if (_clientIdPersisted || clientId.trim().isEmpty) return;
    _clientIdPersisted = true;
    try {
      await store.writeCache(
        _clientIdCacheKey,
        CacheEntry(clientId, DateTime.utc(2099)),
      );
    } catch (_) {
      _clientIdPersisted = false;
    }
  }

  Future<String> _resolveClientId(
    CollectionStore store,
    SyncSession? session, {
    bool persistNow = true,
  }) async {
    final account = session?.username.trim() ?? '';
    if (account.isNotEmpty) {
      return account;
    }
    if (_companionPrefsFuture != null && !_companionPrefsLoaded) {
      await _companionPrefsFuture;
    }
    final existing = _myClientId?.trim() ?? '';
    if (existing.isNotEmpty) {
      return existing;
    }
    if (!_companionPrefsLoaded) {
      try {
        final cached = await store.readCache(_clientIdCacheKey);
        final cachedId = cached?.body.trim() ?? '';
        if (cachedId.isNotEmpty) {
          _myClientId = cachedId;
          _clientIdPersisted = true;
          return cachedId;
        }
      } catch (_) {}
    }
    final created = _generateRandomClientId();
    _myClientId = created;
    _clientIdPersisted = false;
    if (persistNow) {
      await _persistClientId(store, created);
    }
    return created;
  }

  Future<String?> _loadCachedGuestName(CollectionStore store) async {
    if (_companionPrefsFuture != null && !_companionPrefsLoaded) {
      await _companionPrefsFuture;
    }
    final existing = _guestName?.trim() ?? '';
    if (existing.isNotEmpty) return existing;
    if (_companionPrefsLoaded) return null;
    try {
      final cached = await store.readCache(_guestNameCacheKey);
      final clean = cached?.body.trim() ?? '';
      if (clean.isNotEmpty) {
        _guestName = clean;
        return clean;
      }
    } catch (_) {}
    return null;
  }

  Future<void> _saveGuestName(
    CollectionStore store,
    String name, {
    bool persistNow = true,
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final bounded = clean.length > 24 ? clean.substring(0, 24) : clean;
    _guestName = bounded;
    if (!persistNow || _persistedGuestName == bounded) return;
    try {
      await store.writeCache(
        _guestNameCacheKey,
        CacheEntry(bounded, DateTime.utc(2099)),
      );
      _persistedGuestName = bounded;
    } catch (_) {}
  }

  int? _findSeatIndexByClientId(
    Map<String, dynamic> state,
    String clientId,
  ) {
    final rawPlayers = state['players'];
    if (rawPlayers is! List) return null;
    final cleanId = clientId.trim();
    if (cleanId.isEmpty) return null;
    for (var i = 0; i < rawPlayers.length; i++) {
      final seat = rawPlayers[i];
      if (seat is Map) {
        final owner = (seat['claimed_by']?.toString() ?? '').trim();
        if (owner == cleanId) return i;
      }
    }
    return null;
  }

  Future<void> _saveHotkeysPref() async {
    final store = widget.store;
    if (store == null) return;
    try {
      await store.writeCache(
        _hotkeysCacheKey,
        CacheEntry(CompanionHotkey.encodeList(_hotkeys), DateTime.utc(2099)),
      );
    } catch (_) {}
  }

  Future<void> _saveTriggerFlagsPref() async {
    final store = widget.store;
    if (store == null) return;
    try {
      await store.writeCache(
        _triggerFlagsCacheKey,
        CacheEntry(
          TriggerFlag.encodeCustomFlags(_triggerFlags),
          DateTime.utc(2099),
        ),
      );
    } catch (_) {}
  }

  void _resetGame() {
    final preserveRoomClaims =
        _roomCode != null && _players.length == _playerCount;
    final previousPlayers = preserveRoomClaims
        ? List<_PlayerState>.from(_players)
        : const <_PlayerState>[];
    for (final p in _players) {
      p.deltaTimer?.cancel();
    }
    _monarchIndex = null;
    _startingPlayer = null;
    _rouletteIndex = null;
    _focusedPlayerIndex = null;
    _peekingPlayerIndex = null;
    _promptedEnd = false;
    _roomSoundEvent = null;
    _roomTableEvent = null;
    _matchEventsLog.clear();
    _reportedMatch = null;
    _matchNotes = '';
    if (!preserveRoomClaims) {
      _linkedDeckByPlayer.clear();
      _linkedDeckNameByPlayer.clear();
      _explicitNoDeckPlayers.clear();
    }
    _triggerFlags = [
      for (final f in _triggerFlags) f.copyWith(active: false),
    ];
    _matchStartedAt = DateTime.now().toUtc();
    _players = List.generate(
      _playerCount,
      (i) {
        final prev = preserveRoomClaims ? previousPlayers[i] : null;
        return _PlayerState(
          name: prev?.name ?? 'Jogador ${i + 1}',
          life: _startingLife,
          color: _playerColors[i % _playerColors.length],
          commanderDamage: {for (var j = 0; j < _playerCount; j++) j: 0},
          partnerDamage: {for (var j = 0; j < _playerCount; j++) j: 0},
        )
          ..claimedBy = prev?.claimedBy
          ..hasPartner = prev?.hasPartner ?? false
          ..commanderName = prev?.commanderName
          ..commanderImageUri = prev?.commanderImageUri
          ..commanderArtUri = prev?.commanderArtUri
          ..deckName = prev?.deckName;
      },
    );
    if (_mySeatIndex >= _players.length) {
      _mySeatIndex = 0;
    }
    setState(() {});
  }

  void _appendMatchLog(String summary) {
    final clean = summary.trim();
    if (clean.isEmpty) return;
    _matchEventsLog.insert(
      0,
      _MatchLogEntry(at: DateTime.now(), summary: clean),
    );
    while (_matchEventsLog.length > 80) {
      _matchEventsLog.removeLast();
    }
  }

  void _recordLifeLog(
    int playerIdx,
    String playerName,
    int delta,
    int newLife,
  ) {
    if (delta == 0) return;
    final now = DateTime.now();
    final prevLife = newLife - delta;
    if (_matchEventsLog.isNotEmpty) {
      final top = _matchEventsLog.first;
      if (top.coalescedPlayerIdx == playerIdx &&
          top.coalescedKind == 'life' &&
          now.difference(top.at).inMilliseconds < 2500) {
        top.coalescedDelta += delta;
        top.endValue = newLife;
        final sign = top.coalescedDelta > 0
            ? '+${top.coalescedDelta}'
            : '${top.coalescedDelta}';
        top.summary =
            '$playerName: $sign vida (${top.startValue} → ${top.endValue})';
        return;
      }
    }
    final sign = delta > 0 ? '+$delta' : '$delta';
    _matchEventsLog.insert(
      0,
      _MatchLogEntry(
        at: now,
        summary: '$playerName: $sign vida ($prevLife → $newLife)',
        coalescedPlayerIdx: playerIdx,
        coalescedKind: 'life',
        coalescedDelta: delta,
        startValue: prevLife,
        endValue: newLife,
      ),
    );
    while (_matchEventsLog.length > 80) {
      _matchEventsLog.removeLast();
    }
  }

  void _recordCommanderDamageLog({
    required int defenderIdx,
    required int attackerIdx,
    required int delta,
    required int totalDamage,
    bool isPartner = false,
  }) {
    if (delta == 0) return;
    final defenderName = _players[defenderIdx].name;
    final attackerName = _players[attackerIdx].name;
    final sign = delta > 0 ? '+$delta' : '$delta';
    final kind = isPartner ? 'Dano Parceiro' : 'Dano Cmdr';
    _appendMatchLog(
      '$defenderName: $sign $kind de $attackerName (total $totalDamage)',
    );
  }

  String _localActorName() {
    if (_players.isEmpty) return 'Jogador';
    final idx = _mySeatIndex.clamp(0, _players.length - 1);
    final raw = _players[idx].name.trim();
    if (raw.isEmpty) return 'Jogador';
    return raw.length > 24 ? raw.substring(0, 24) : raw;
  }

  void _emitTableEvent(
    String kind,
    String label, {
    bool updateStartingPlayer = false,
    int? startingPlayer,
  }) {
    final cleanLabel = label.length > 120 ? label.substring(0, 120) : label;
    _appendMatchLog(cleanLabel);
    if (_roomCode == null) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final seq = (_lastHandledTableEventSeq != null &&
            nowMs <= _lastHandledTableEventSeq!)
        ? _lastHandledTableEventSeq! + 1
        : nowMs;
    final event = <String, dynamic>{
      'seq': seq,
      'kind': kind,
      'label': cleanLabel,
      'by': _localActorName(),
    };
    setState(() {
      _lastHandledTableEventSeq = seq;
      _roomTableEvent = event;
    });
    _scheduleRoomPush(
      immediate: true,
      record: (p) {
        if (updateStartingPlayer) {
          p.startingPlayerChanged = true;
          p.startingPlayer = startingPlayer;
        }
        p.tableEvent = event;
      },
    );
  }

  void _applyDeltaToPlayer(_PlayerState player, int delta) {
    player.life += delta;
    player.recentDelta += delta;
    player.deltaTimer?.cancel();
    player.deltaTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) {
        setState(() => player.recentDelta = 0);
      }
    });
  }

  void _changeLife(int index, int delta) {
    setState(() {
      _applyDeltaToPlayer(_players[index], delta);
      _recordLifeLog(index, _players[index].name, delta, _players[index].life);
    });
    _checkAutoMatchEnd();
    _scheduleRoomPush(record: (p) => p.player(index).lifeDelta += delta);
  }

  void _applyHotkey(int slotIndex) {
    if (slotIndex < 0 || slotIndex >= _hotkeys.length || _players.isEmpty) {
      return;
    }
    final hotkey = _hotkeys[slotIndex];
    final myIdx = _mySeatIndex.clamp(0, _players.length - 1);
    final opponentCount = _players.length - 1;
    final effectiveSelfDelta = hotkey.drainPerOpponent
        ? hotkey.selfDelta * opponentCount
        : hotkey.selfDelta;

    final deltas = <int, int>{};
    setState(() {
      for (var i = 0; i < _players.length; i++) {
        final delta = i == myIdx ? effectiveSelfDelta : hotkey.opponentsDelta;
        if (delta != 0) {
          _applyDeltaToPlayer(_players[i], delta);
          deltas[i] = delta;
          _recordLifeLog(i, _players[i].name, delta, _players[i].life);
        }
      }
    });
    _checkAutoMatchEnd();
    if (deltas.isNotEmpty) {
      _scheduleRoomPush(
        record: (p) {
          for (final entry in deltas.entries) {
            p.player(entry.key).lifeDelta += entry.value;
          }
        },
      );
    }
  }

  Future<void> _editHotkey(int slotIndex) async {
    if (slotIndex < 0 || slotIndex >= _hotkeys.length) return;
    final updated = await showHotkeyEditorDialog(
      context,
      slotIndex: slotIndex,
      initial: _hotkeys[slotIndex],
    );
    if (updated == null || !mounted) return;
    setState(() {
      final next = List<CompanionHotkey>.from(_hotkeys);
      next[slotIndex] = updated;
      _hotkeys = next;
    });
    await _saveHotkeysPref();
  }

  void _toggleTriggerFlag(String flagId) {
    setState(() {
      _triggerFlags = [
        for (final f in _triggerFlags)
          if (f.id == flagId) f.copyWith(active: !f.active) else f,
      ];
    });
  }

  Future<void> _addCustomTriggerFlag() async {
    final label = await showAddTriggerFlagDialog(context);
    if (label == null || label.trim().isEmpty || !mounted) return;
    final clean = label.trim();
    final exists = _triggerFlags.any(
      (f) => f.label.toLowerCase() == clean.toLowerCase(),
    );
    if (exists) {
      setState(() {
        _triggerFlags = [
          for (final f in _triggerFlags)
            if (f.label.toLowerCase() == clean.toLowerCase())
              f.copyWith(active: true)
            else
              f,
        ];
      });
      return;
    }
    final customId =
        'custom_${DateTime.now().microsecondsSinceEpoch}_${clean.toLowerCase()}';
    setState(() {
      _triggerFlags = [
        ..._triggerFlags,
        TriggerFlag(
          id: customId,
          label: clean,
          active: true,
          isCustom: true,
        ),
      ];
    });
    await _saveTriggerFlagsPref();
  }

  Future<void> _removeTriggerFlag(String flagId) async {
    setState(() {
      _triggerFlags = [
        for (final f in _triggerFlags)
          if (!(f.id == flagId && f.isCustom)) f,
      ];
    });
    await _saveTriggerFlagsPref();
  }

  Map<String, dynamic>? _normalizeSoundEvent(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id']?.toString() ?? '').trim();
    final seq = (raw['seq'] as num?)?.toInt();
    if (id.isEmpty || seq == null || seq < 0) return null;
    final by = (raw['by']?.toString() ?? '').trim();
    return <String, dynamic>{
      'id': id,
      'seq': seq,
      if (by.isNotEmpty) 'by': by.length > 24 ? by.substring(0, 24) : by,
    };
  }

  Map<String, dynamic>? _normalizeTableEvent(Object? raw) {
    if (raw is! Map) return null;
    final seq = (raw['seq'] as num?)?.toInt();
    final kind = (raw['kind']?.toString() ?? '').trim();
    final label = (raw['label']?.toString() ?? '').trim();
    if (seq == null || seq < 0 || kind.isEmpty || label.isEmpty) return null;
    final by = (raw['by']?.toString() ?? '').trim();
    return <String, dynamic>{
      'seq': seq,
      'kind': kind,
      'label': label.length > 120 ? label.substring(0, 120) : label,
      if (by.isNotEmpty) 'by': by.length > 24 ? by.substring(0, 24) : by,
    };
  }

  Map<String, dynamic>? _normalizeReportedMatch(Object? raw) {
    if (raw is! Map) return null;
    final playedAt = (raw['played_at'] as num?)?.toInt();
    if (playedAt == null || playedAt <= 0) return null;
    return Map<String, dynamic>.from(
      raw.map((k, v) => MapEntry(k.toString(), v)),
    );
  }

  int? _extractReportedMatchAt(Map<String, dynamic> state) {
    final normalized = _normalizeReportedMatch(state['reported_match']);
    return (normalized?['played_at'] as num?)?.toInt();
  }

  Map<String, dynamic> _exportRoomState() => {
        'player_count': _playerCount,
        'starting_life': _startingLife,
        'monarch_index': _monarchIndex,
        'starting_player': _startingPlayer,
        if (_roomSoundEvent != null)
          'sound_event': Map<String, dynamic>.from(_roomSoundEvent!),
        if (_roomTableEvent != null)
          'table_event': Map<String, dynamic>.from(_roomTableEvent!),
        if (_reportedMatch != null)
          'reported_match': Map<String, dynamic>.from(_reportedMatch!),
        'players': _players
            .map(
              (p) => {
                'name': p.name,
                if (p.claimedBy != null && p.claimedBy!.isNotEmpty)
                  'claimed_by': p.claimedBy,
                'life': p.life,
                'poison': p.poison,
                'commander_tax': p.commanderTax,
                'energy': p.energy,
                'has_partner': p.hasPartner,
                if (p.commanderName != null && p.commanderName!.isNotEmpty)
                  'commander_name': p.commanderName,
                if (p.commanderImageUri != null &&
                    p.commanderImageUri!.isNotEmpty)
                  'commander_image_uri': p.commanderImageUri,
                if (p.commanderArtUri != null &&
                    p.commanderArtUri!.isNotEmpty)
                  'commander_art_uri': p.commanderArtUri,
                if (p.deckName != null && p.deckName!.isNotEmpty)
                  'deck_name': p.deckName,
                'commander_damage': p.commanderDamage
                    .map((k, v) => MapEntry(k.toString(), v)),
                'partner_damage': p.partnerDamage
                    .map((k, v) => MapEntry(k.toString(), v)),
                'mana_pool': p.manaPool,
              },
            )
            .toList(),
      };

  bool _isRoomStateEquivalent(Map<String, dynamic> state) {
    final count = (state['player_count'] as num?)?.toInt() ?? _playerCount;
    final startLife = (state['starting_life'] as num?)?.toInt() ?? _startingLife;
    final monarch = (state['monarch_index'] as num?)?.toInt();
    final rawStarting = (state['starting_player'] as num?)?.toInt();
    final rawPlayers = state['players'] as List? ?? const [];
    final startingPlayer = (rawStarting != null &&
            rawStarting >= 0 &&
            rawStarting < rawPlayers.length)
        ? rawStarting
        : null;
    final incomingSound = _normalizeSoundEvent(state['sound_event']);
    final incomingSeq = (incomingSound?['seq'] as num?)?.toInt();
    final incomingId = incomingSound?['id'] as String?;
    final localSeq = (_roomSoundEvent?['seq'] as num?)?.toInt();
    final localId = _roomSoundEvent?['id'] as String?;
    if (incomingSeq != localSeq || incomingId != localId) {
      return false;
    }
    final incomingTableEvent = _normalizeTableEvent(state['table_event']);
    final incomingTableSeq = (incomingTableEvent?['seq'] as num?)?.toInt();
    final incomingTableKind = incomingTableEvent?['kind'] as String?;
    final incomingTableLabel = incomingTableEvent?['label'] as String?;
    final localTableSeq = (_roomTableEvent?['seq'] as num?)?.toInt();
    final localTableKind = _roomTableEvent?['kind'] as String?;
    final localTableLabel = _roomTableEvent?['label'] as String?;
    if (incomingTableSeq != localTableSeq ||
        incomingTableKind != localTableKind ||
        incomingTableLabel != localTableLabel) {
      return false;
    }
    final incomingMatch = _normalizeReportedMatch(state['reported_match']);
    final incomingMatchAt = (incomingMatch?['played_at'] as num?)?.toInt();
    final incomingMatchUpdated =
        (incomingMatch?['updated_at'] as num?)?.toInt();
    final localMatchAt = (_reportedMatch?['played_at'] as num?)?.toInt();
    final localMatchUpdated =
        (_reportedMatch?['updated_at'] as num?)?.toInt();
    if (incomingMatchAt != localMatchAt ||
        incomingMatchUpdated != localMatchUpdated) {
      return false;
    }
    if (count.clamp(2, 6) != _playerCount ||
        startLife != _startingLife ||
        monarch != _monarchIndex ||
        startingPlayer != _startingPlayer ||
        rawPlayers.length != _players.length) {
      return false;
    }
    for (var i = 0; i < rawPlayers.length; i++) {
      final raw = (rawPlayers[i] as Map).cast<String, dynamic>();
      final local = _players[i];
      if ((raw['name'] as String? ?? 'Jogador ${i + 1}') != local.name ||
          ((raw['life'] as num?)?.toInt() ?? _startingLife) != local.life ||
          ((raw['poison'] as num?)?.toInt() ?? 0) != local.poison ||
          ((raw['commander_tax'] as num?)?.toInt() ?? 0) != local.commanderTax ||
          ((raw['energy'] as num?)?.toInt() ?? 0) != local.energy ||
          (raw['has_partner'] == true) != local.hasPartner) {
        return false;
      }
      final rawClaimedBy = (raw['claimed_by'] as String?)?.trim();
      final normClaimedBy =
          (rawClaimedBy == null || rawClaimedBy.isEmpty) ? null : rawClaimedBy;
      final rawCmdrName = (raw['commander_name'] as String?)?.trim();
      final normCmdrName =
          (rawCmdrName == null || rawCmdrName.isEmpty) ? null : rawCmdrName;
      final rawCmdrImg = (raw['commander_image_uri'] as String?)?.trim();
      final normCmdrImg =
          (rawCmdrImg == null || rawCmdrImg.isEmpty) ? null : rawCmdrImg;
      final rawCmdrArt = (raw['commander_art_uri'] as String?)?.trim();
      final normCmdrArt = (rawCmdrArt != null && rawCmdrArt.isNotEmpty)
          ? rawCmdrArt
          : deriveArtCropFromImageUri(normCmdrImg);
      final rawDeckName = (raw['deck_name'] as String?)?.trim();
      final normDeckName =
          (rawDeckName == null || rawDeckName.isEmpty) ? null : rawDeckName;
      if (normClaimedBy != local.claimedBy ||
          normCmdrName != local.commanderName ||
          normCmdrImg != local.commanderImageUri ||
          normCmdrArt != local.commanderArtUri ||
          normDeckName != local.deckName) {
        return false;
      }
      final cmdrRaw =
          (raw['commander_damage'] as Map?)?.cast<String, dynamic>() ?? const {};
      final partRaw =
          (raw['partner_damage'] as Map?)?.cast<String, dynamic>() ?? const {};
      for (var j = 0; j < rawPlayers.length; j++) {
        if (((cmdrRaw['$j'] as num?)?.toInt() ?? 0) !=
                (local.commanderDamage[j] ?? 0) ||
            ((partRaw['$j'] as num?)?.toInt() ?? 0) !=
                (local.partnerDamage[j] ?? 0)) {
          return false;
        }
      }
      final manaRaw =
          (raw['mana_pool'] as Map?)?.cast<String, dynamic>() ?? const {};
      for (final entry in local.manaPool.entries) {
        if (((manaRaw[entry.key] as num?)?.toInt() ?? 0) != entry.value) {
          return false;
        }
      }
    }
    return true;
  }

  void _applyRoomState(Map<String, dynamic> state, {bool force = false}) {
    final count = (state['player_count'] as num?)?.toInt() ?? _playerCount;
    final startLife = (state['starting_life'] as num?)?.toInt() ?? _startingLife;
    final monarch = (state['monarch_index'] as num?)?.toInt();
    final rawPlayers = state['players'] as List? ?? const [];
    if (rawPlayers.isEmpty) return;
    final rawStarting = (state['starting_player'] as num?)?.toInt();
    final startingPlayer = (rawStarting != null &&
            rawStarting >= 0 &&
            rawStarting < rawPlayers.length)
        ? rawStarting
        : null;
    final incomingSound = _normalizeSoundEvent(state['sound_event']);
    final incomingSeq = (incomingSound?['seq'] as num?)?.toInt();
    final incomingId = incomingSound?['id'] as String?;
    final incomingTableEvent = _normalizeTableEvent(state['table_event']);
    final incomingTableSeq = (incomingTableEvent?['seq'] as num?)?.toInt();
    final incomingTableLabel = incomingTableEvent?['label'] as String?;
    final incomingMatch = _normalizeReportedMatch(state['reported_match']);
    final incomingMatchAt = (incomingMatch?['played_at'] as num?)?.toInt();
    if (!force && _isRoomStateEquivalent(state)) return;

    final shouldPlaySound = !force &&
        incomingSound != null &&
        incomingId != null &&
        incomingSeq != null &&
        (_lastHandledSoundSeq == null || incomingSeq > _lastHandledSoundSeq!);

    final shouldHandleTableEvent = !force &&
        incomingTableEvent != null &&
        incomingTableSeq != null &&
        incomingTableLabel != null &&
        incomingTableSeq != _lastHandledTableEventSeq;

    final shouldImportMatch = !force &&
        !_isRoomHost &&
        incomingMatch != null &&
        incomingMatchAt != null &&
        incomingMatchAt != _lastImportedMatchAt;

    _applyingRemote = true;
    final previousPlayers = _players;
    final prevMonarch = _monarchIndex;
    final preserveDeltas = !force && previousPlayers.length == rawPlayers.length;
    if (!preserveDeltas) {
      for (final p in previousPlayers) {
        p.deltaTimer?.cancel();
      }
    }
    setState(() {
      _playerCount = count.clamp(2, 6);
      _startingLife = startLife;
      _monarchIndex = monarch;
      _startingPlayer = startingPlayer;
      _roomSoundEvent = incomingSound;
      _roomTableEvent = incomingTableEvent;
      _reportedMatch = incomingMatch;
      if (force && incomingMatchAt != null) {
        _lastImportedMatchAt = incomingMatchAt;
      } else if (shouldImportMatch) {
        _lastImportedMatchAt = incomingMatchAt;
      }
      if (incomingSeq != null &&
          (_lastHandledSoundSeq == null ||
              incomingSeq > _lastHandledSoundSeq!)) {
        _lastHandledSoundSeq = incomingSeq;
      }
      if (force && incomingTableSeq != null) {
        _lastHandledTableEventSeq = incomingTableSeq;
      } else if (shouldHandleTableEvent) {
        _lastHandledTableEventSeq = incomingTableSeq;
      }
      _players = List.generate(rawPlayers.length, (i) {
        final raw = (rawPlayers[i] as Map).cast<String, dynamic>();
        final cmdrRaw =
            (raw['commander_damage'] as Map?)?.cast<String, dynamic>() ?? const {};
        final partRaw =
            (raw['partner_damage'] as Map?)?.cast<String, dynamic>() ?? const {};
        final manaRaw =
            (raw['mana_pool'] as Map?)?.cast<String, dynamic>() ?? const {};
        final rawClaimedBy = (raw['claimed_by'] as String?)?.trim();
        final rawCmdrName = (raw['commander_name'] as String?)?.trim();
        final rawCmdrImg = (raw['commander_image_uri'] as String?)?.trim();
        final normCmdrImg =
            (rawCmdrImg == null || rawCmdrImg.isEmpty) ? null : rawCmdrImg;
        final rawCmdrArt = (raw['commander_art_uri'] as String?)?.trim();
        final resolvedCmdrArt = (rawCmdrArt != null && rawCmdrArt.isNotEmpty)
            ? rawCmdrArt
            : deriveArtCropFromImageUri(normCmdrImg);
        final rawDeckName = (raw['deck_name'] as String?)?.trim();
        final newLife = (raw['life'] as num?)?.toInt() ?? _startingLife;
        final prev = preserveDeltas ? previousPlayers[i] : null;
        if (prev != null && prev.life != newLife) {
          prev.deltaTimer?.cancel();
        }
        final p = _PlayerState(
          name: raw['name'] as String? ?? 'Jogador ${i + 1}',
          life: newLife,
          color: _playerColors[i % _playerColors.length],
          commanderDamage: {
            for (var j = 0; j < rawPlayers.length; j++)
              j: (cmdrRaw['$j'] as num?)?.toInt() ?? 0,
          },
          partnerDamage: {
            for (var j = 0; j < rawPlayers.length; j++)
              j: (partRaw['$j'] as num?)?.toInt() ?? 0,
          },
        )
          ..claimedBy = (rawClaimedBy == null || rawClaimedBy.isEmpty)
              ? null
              : rawClaimedBy
          ..poison = (raw['poison'] as num?)?.toInt() ?? 0
          ..commanderTax = (raw['commander_tax'] as num?)?.toInt() ?? 0
          ..energy = (raw['energy'] as num?)?.toInt() ?? 0
          ..hasPartner = raw['has_partner'] == true
          ..commanderName =
              (rawCmdrName == null || rawCmdrName.isEmpty) ? null : rawCmdrName
          ..commanderImageUri = normCmdrImg
          ..commanderArtUri = resolvedCmdrArt
          ..deckName =
              (rawDeckName == null || rawDeckName.isEmpty) ? null : rawDeckName;
        if (prev != null && prev.life == newLife) {
          p.recentDelta = prev.recentDelta;
          p.deltaTimer = prev.deltaTimer;
        }
        for (final entry in manaRaw.entries) {
          if (p.manaPool.containsKey(entry.key)) {
            p.manaPool[entry.key] = (entry.value as num?)?.toInt() ?? 0;
          }
        }
        return p;
      });
      if (_focusedPlayerIndex != null &&
          _focusedPlayerIndex! >= _players.length) {
        _focusedPlayerIndex = null;
      }
      if (_peekingPlayerIndex != null &&
          _peekingPlayerIndex! >= _players.length) {
        _peekingPlayerIndex = null;
      }
    });
    _applyingRemote = false;

    if (!force && preserveDeltas) {
      if (monarch != prevMonarch) {
        if (monarch != null && monarch >= 0 && monarch < _players.length) {
          _appendMatchLog('${_players[monarch].name} assumiu o Monarca');
        } else if (monarch == null &&
            prevMonarch != null &&
            prevMonarch >= 0 &&
            prevMonarch < previousPlayers.length) {
          _appendMatchLog(
            '${previousPlayers[prevMonarch].name} perdeu o Monarca',
          );
        }
      }
      for (var i = 0; i < _players.length; i++) {
        final prev = previousPlayers[i];
        final curr = _players[i];
        var totalCmdrDiff = 0;
        for (var j = 0; j < _players.length; j++) {
          final cmdrDiff =
              (curr.commanderDamage[j] ?? 0) - (prev.commanderDamage[j] ?? 0);
          if (cmdrDiff != 0) {
            totalCmdrDiff += cmdrDiff;
            _recordCommanderDamageLog(
              defenderIdx: i,
              attackerIdx: j,
              delta: cmdrDiff,
              totalDamage: curr.commanderDamage[j] ?? 0,
            );
          }
          final partDiff =
              (curr.partnerDamage[j] ?? 0) - (prev.partnerDamage[j] ?? 0);
          if (partDiff != 0) {
            totalCmdrDiff += partDiff;
            _recordCommanderDamageLog(
              defenderIdx: i,
              attackerIdx: j,
              delta: partDiff,
              totalDamage: curr.partnerDamage[j] ?? 0,
              isPartner: true,
            );
          }
        }
        final lifeDiff = curr.life - prev.life;
        if (lifeDiff != 0 &&
            (totalCmdrDiff == 0 || lifeDiff != -totalCmdrDiff)) {
          _recordLifeLog(i, curr.name, lifeDiff, curr.life);
        }
        final poisonDiff = curr.poison - prev.poison;
        if (poisonDiff != 0) {
          final sign = poisonDiff > 0 ? '+$poisonDiff' : '$poisonDiff';
          _appendMatchLog('${curr.name}: $sign Veneno (total ${curr.poison})');
        }
        final taxDiff = curr.commanderTax - prev.commanderTax;
        if (taxDiff != 0) {
          final sign = taxDiff > 0 ? '+$taxDiff' : '$taxDiff';
          _appendMatchLog(
            '${curr.name}: $sign Taxa Cmdr (total ${curr.commanderTax})',
          );
        }
        final energyDiff = curr.energy - prev.energy;
        if (energyDiff != 0) {
          final sign = energyDiff > 0 ? '+$energyDiff' : '$energyDiff';
          _appendMatchLog('${curr.name}: $sign Energia (total ${curr.energy})');
        }
      }
    }

    if (shouldHandleTableEvent) {
      _appendMatchLog(incomingTableLabel);
      _showBanner(incomingTableLabel);
    }

    if (shouldPlaySound) {
      final asset =
          AchievementCatalog.byId(incomingId)?.soundAsset ??
          (incomingId == AchievementCatalog.pakalId
              ? AchievementAudio.pakalSoundAsset
              : null);
      if (asset != null) {
        unawaited(AchievementAudio.playAsset(asset));
      }
    }
    if (shouldImportMatch) {
      unawaited(_importReportedMatch(incomingMatch));
    }
    if (!force && incomingMatch == null) {
      _checkAutoMatchEnd();
    }
  }

  Future<void> _importReportedMatch(Map<String, dynamic> raw) async {
    final store = widget.store;
    if (store == null) return;
    final playedAtMs = (raw['played_at'] as num?)?.toInt();
    if (playedAtMs == null || playedAtMs <= 0) return;

    try {
      final existing = await store.matches();
      if (existing.any(
        (m) => m.playedAt.toUtc().millisecondsSinceEpoch == playedAtMs,
      )) {
        return;
      }

      final parsed = MatchRecord.fromJson(raw);
      final myIdx = parsed.participants.isEmpty
          ? 0
          : _mySeatIndex.clamp(0, parsed.participants.length - 1);
      final localDecks = await store.decks();
      final linkedDeckId = _linkedDeckByPlayer[myIdx];
      Deck? matchedDeck = linkedDeckId == null
          ? null
          : localDecks.where((d) => d.id == linkedDeckId).firstOrNull;
      final seatDeckName = (parsed.participants.isNotEmpty
              ? parsed.participants[myIdx].deckName
              : (_linkedDeckNameByPlayer[myIdx] ??
                  (myIdx < _players.length ? _players[myIdx].deckName : null) ??
                  ''))
          .trim()
          .toLowerCase();
      if (matchedDeck == null && seatDeckName.isNotEmpty) {
        matchedDeck = localDecks
            .where((d) => d.name.trim().toLowerCase() == seatDeckName)
            .firstOrNull;
      }
      final adjustedParticipants = [
        for (var i = 0; i < parsed.participants.length; i++)
          parsed.participants[i].copyWith(
            isSelf: i == myIdx,
            deckName: (i == myIdx &&
                    parsed.participants[i].deckName.trim().isEmpty &&
                    matchedDeck != null)
                ? matchedDeck.name
                : null,
          ),
      ];

      final personalNotes = _matchNotes.trim();
      final finalNotes =
          personalNotes.isNotEmpty ? personalNotes : parsed.notes.trim();

      final savedMatch = await store.saveMatch(
        parsed.copyWith(
          deckId: matchedDeck?.id,
          participants: adjustedParticipants,
          notes: finalNotes,
        ),
      );
      final linkedCards = matchedDeck?.id == null
          ? null
          : await store.deckCards(matchedDeck!.id!);
      final matched = checkMatchAchievements(
        savedMatch,
        deck: matchedDeck,
        deckCards: linkedCards,
      );
      var newlyUnlockedPakal = false;
      for (final achievement in matched) {
        final unlockedNow = await store.unlockAchievement(achievement.id);
        if (unlockedNow && achievement.id == AchievementCatalog.pakalId) {
          newlyUnlockedPakal = true;
        }
      }
      await syncProgressAchievements(store);

      if (!mounted) return;
      _showBanner('Partida salva no seu histórico!');
      if (matched.isNotEmpty) {
        setState(() {
          _unlockedAchievementIds = {
            ..._unlockedAchievementIds,
            for (final a in matched) a.id,
          };
          if (matched.any((a) => a.id == AchievementCatalog.pakalId)) {
            _pakalUnlocked = true;
            _pinnedAchievementId ??= AchievementCatalog.pakalId;
          }
        });
      }
      if (newlyUnlockedPakal) {
        unawaited(AchievementAudio.playPakal());
        await _showPakalUnlockedDialog();
      }
    } catch (_) {}
  }

  SyncClient _makeSyncClient(CollectionStore store) => _cachedSyncClient ??=
      SyncClient(
        store: store,
        client: widget.syncHttpClient ?? (_ownedSyncClient ??= http.Client()),
      );

  void _toggleMultiplayerView() {
    setState(() {
      _focusedMultiplayerView = !_focusedMultiplayerView;
      _peekingPlayerIndex = null;
    });
  }

  Future<void> _persistActiveRoom() async {
    final store = widget.store;
    final code = _roomCode;
    final serverUrl = _roomServerUrl;
    if (store == null ||
        _isLocalHost ||
        code == null ||
        serverUrl == null ||
        code.trim().isEmpty ||
        serverUrl.trim().isEmpty) {
      return;
    }
    final now = DateTime.now().toUtc();
    final cached = CachedActiveRoom(
      roomCode: code.trim().toUpperCase(),
      serverUrl: serverUrl.trim(),
      token: (_roomToken != null && _roomToken!.trim().isNotEmpty)
          ? _roomToken!.trim()
          : null,
      isRoomHost: _isRoomHost,
      mySeatIndex: _mySeatIndex,
      savedAt: now,
    );
    syncBrowserRoomUrl(cached.toPayload());
    try {
      await store.writeCache(
        CachedActiveRoom.cacheKey,
        CacheEntry(
          jsonEncode(cached.toJson()),
          now.add(CachedActiveRoom.maxAge),
        ),
      );
    } catch (_) {}
  }

  Future<void> _clearActiveRoomCache() async {
    syncBrowserRoomUrl(null);
    if (mounted) {
      setState(() {
        _pendingReconnectRoom = null;
        _cachedActiveRoomOnBoot = null;
        _reconnectBusy = false;
      });
    } else {
      _pendingReconnectRoom = null;
      _cachedActiveRoomOnBoot = null;
      _reconnectBusy = false;
    }
    final store = widget.store;
    if (store == null) return;
    try {
      await store.writeCache(
        CachedActiveRoom.cacheKey,
        CacheEntry('', DateTime.utc(2099)),
      );
    } catch (_) {}
  }

  Future<void> _reconnectFromCache(CachedActiveRoom cached) async {
    final store = widget.store;
    if (!mounted || store == null || _reconnectBusy || _roomCode != null) {
      return;
    }
    setState(() => _reconnectBusy = true);
    final client = _makeSyncClient(store);
    try {
      try {
        await _connectToExistingRoom(
          client: client,
          serverUrl: cached.serverUrl,
          code: cached.roomCode,
          token: cached.token,
          preferredSeat: cached.mySeatIndex,
          preserveHostRole: cached.isRoomHost,
        );
      } on SyncException catch (e) {
        if (e.statusCode == 409) {
          await _connectToExistingRoom(
            client: client,
            serverUrl: cached.serverUrl,
            code: cached.roomCode,
            token: cached.token,
            preserveHostRole: cached.isRoomHost,
          );
        } else {
          rethrow;
        }
      }
    } on SyncException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404) {
        await _clearActiveRoomCache();
        if (mounted) {
          _showBanner('A sala ${cached.roomCode} não está mais ativa.');
        }
      } else {
        setState(() => _reconnectBusy = false);
        _showBanner(e.message);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _reconnectBusy = false);
      _showBanner(
        'Não foi possível reconectar à sala ${cached.roomCode}: $e',
      );
    }
  }

  Future<void> _leaveRoom({bool clearState = true}) async {
    _roomPollTimer?.cancel();
    _roomPollTimer = null;
    _roomSseReconnectTimer?.cancel();
    _roomSseReconnectTimer = null;
    _roomPushDebounce?.cancel();
    _roomPushDebounce = null;
    _roomPushRetryTimer?.cancel();
    _roomPushRetryTimer = null;
    _roomPushRetryCount = 0;
    _roomLastSyncFailed = false;
    _sseReconnectAttempts = 0;
    final sseSub = _roomSseSub;
    _roomSseSub = null;
    if (sseSub != null) {
      await sseSub.cancel().catchError((_) {});
    }
    _pendingRoomChanges.clear();
    _deferredRemoteSnap = null;
    _roomSoundEvent = null;
    _lastHandledSoundSeq = null;
    _reportedMatch = null;
    _lastImportedMatchAt = null;
    final host = _localRoomHost;
    _localRoomHost = null;
    if (host != null) {
      await host.stop().catchError((_) {});
    }
    if (!clearState) return;
    if (mounted) {
      setState(() {
        _roomCode = null;
        _roomServerUrl = null;
        _roomToken = null;
        _isLocalHost = false;
        _isRoomHost = false;
        _roomVersion = 0;
        _sseConnected = false;
        _roomSupportsSse = true;
        _roomSupportsPatch = true;
        _focusedMultiplayerView = false;
        _focusedPlayerIndex = null;
        _peekingPlayerIndex = null;
        _pendingReconnectRoom = null;
        _reconnectBusy = false;
      });
    }
    await _clearActiveRoomCache();
  }

  Future<void> _connectToExistingRoom({
    required SyncClient client,
    required String serverUrl,
    required String code,
    String? token,
    String? playerName,
    int? preferredSeat,
    bool preserveHostRole = false,
    SyncSession? sessionOverride,
    bool sessionAlreadyLoaded = false,
  }) async {
    final cleanServer = serverUrl.trim();
    final cleanCode = code.trim().toUpperCase();
    final cleanToken =
        (token != null && token.trim().isNotEmpty) ? token.trim() : null;
    final session = sessionAlreadyLoaded
        ? sessionOverride
        : (sessionOverride ??
              await client.loadSession().catchError((_) => null));
    final clientId = await _resolveClientId(
      client.store,
      session,
      persistNow: false,
    );
    final rawName = (playerName ?? '').trim();
    final cachedGuest =
        (session == null && rawName.isEmpty)
            ? await _loadCachedGuestName(client.store)
            : null;
    final rawDisplay = rawName.isNotEmpty
        ? rawName
        : (session?.username.trim().isNotEmpty == true
              ? session!.username.trim()
              : (cachedGuest ?? ''));
    final displayName = rawDisplay.length > 24
        ? rawDisplay.substring(0, 24)
        : rawDisplay;
    final shouldPersistGuestName =
        session == null &&
        displayName.isNotEmpty &&
        _persistedGuestName != displayName;
    if (shouldPersistGuestName) {
      await _saveGuestName(client.store, displayName, persistNow: false);
    }

    var snap = await client.fetchMatchRoom(
      cleanServer,
      cleanCode,
      roomToken: cleanToken,
    );
    var supportsPatch = true;
    try {
      snap = await client.patchMatchRoom(
        cleanServer,
        cleanCode,
        {
          'claim_seat': {
            'client_id': clientId,
            if (displayName.isNotEmpty) 'name': displayName,
            if (preferredSeat != null) 'preferred_index': preferredSeat,
          },
        },
        session: session,
        roomToken: cleanToken,
      );
    } on SyncException catch (e) {
      if (e.statusCode == 404 || e.statusCode == 405 || e.statusCode == 501) {
        supportsPatch = false;
      } else {
        rethrow;
      }
    }
    if (!mounted) return;
    final rawPlayers = snap.state['players'] as List? ?? const [];
    final claimedIdx = _findSeatIndexByClientId(snap.state, clientId);
    final resolvedSeat = claimedIdx ??
        (preferredSeat != null &&
                preferredSeat >= 0 &&
                preferredSeat < rawPlayers.length
            ? preferredSeat
            : 0);

    await _leaveRoom(clearState: false);
    if (!mounted) return;
    setState(() {
      _roomServerUrl = cleanServer;
      _roomCode = snap.code;
      _roomToken = cleanToken;
      _isLocalHost = false;
      _isRoomHost = preserveHostRole;
      _roomSupportsPatch = supportsPatch;
      _myClientId = clientId;
      _mySeatIndex = resolvedSeat;
      _promptedEnd = false;
      _lastImportedMatchAt = _extractReportedMatchAt(snap.state);
      _roomVersion = snap.version;
      _focusedMultiplayerView = true;
      _focusedPlayerIndex = null;
      _peekingPlayerIndex = null;
      _pendingReconnectRoom = null;
      _reconnectBusy = false;
      _reconnectDismissed = false;
    });
    _applyRoomState(snap.state, force: true);
    _startRoomSync();
    _roomSupportsPatch = supportsPatch;
    _showBanner('Conectado à sala ${snap.code}');
    await _persistActiveRoom();
    if (shouldPersistGuestName) {
      await _saveGuestName(client.store, displayName);
    }
    if (session == null && !_clientIdPersisted) {
      await _persistClientId(client.store, clientId);
    }
  }

  Future<void> _joinRoomFromPayload(RoomQrPayload payload) async {
    final store = widget.store;
    if (!mounted || store == null) return;
    if (_companionPrefsFuture != null && !_companionPrefsLoaded) {
      await _companionPrefsFuture;
    }
    if (!mounted) return;
    final client = _makeSyncClient(store);
    final SyncSession? session;
    if (_prefetchedSessionLoaded) {
      session = _prefetchedSession;
      _prefetchedSession = null;
      _prefetchedSessionLoaded = false;
    } else {
      session = await client.loadSession().catchError((_) => null);
    }
    final cachedGuest =
        session == null ? await _loadCachedGuestName(store) : null;
    final cachedRoom = _cachedActiveRoomOnBoot;
    final matchesCachedRoom =
        cachedRoom != null &&
        cachedRoom.roomCode == payload.code.trim().toUpperCase();
    var serverUrl = payload.serverUrl?.trim() ?? '';
    if (serverUrl.isEmpty) {
      serverUrl = (session != null && session.serverUrl.trim().isNotEmpty)
          ? session.serverUrl.trim()
          : (matchesCachedRoom
                ? cachedRoom.serverUrl
                : SyncClient.defaultServerUrl);
    }
    if (!matchesCachedRoom &&
        session == null &&
        (cachedGuest == null || cachedGuest.isEmpty)) {
      if (!mounted) return;
      await _openMultiplayerRoomDialog(
        initialJoinPayload: RoomQrPayload(
          serverUrl: serverUrl,
          code: payload.code,
          token: payload.token,
        ),
      );
      return;
    }
    try {
      try {
        await _connectToExistingRoom(
          client: client,
          serverUrl: serverUrl,
          code: payload.code,
          token: payload.token ?? (matchesCachedRoom ? cachedRoom.token : null),
          playerName: session?.username ?? cachedGuest,
          preferredSeat: matchesCachedRoom ? cachedRoom.mySeatIndex : null,
          preserveHostRole: matchesCachedRoom && cachedRoom.isRoomHost,
          sessionOverride: session,
          sessionAlreadyLoaded: true,
        );
      } on SyncException catch (e) {
        if (matchesCachedRoom && e.statusCode == 409) {
          await _connectToExistingRoom(
            client: client,
            serverUrl: serverUrl,
            code: payload.code,
            token: payload.token ?? cachedRoom.token,
            playerName: session?.username ?? cachedGuest,
            preserveHostRole: cachedRoom.isRoomHost,
            sessionOverride: session,
            sessionAlreadyLoaded: true,
          );
        } else {
          rethrow;
        }
      }
    } catch (e) {
      if (!mounted) return;
      _showBanner(
        e is SyncException
            ? e.message
            : 'Não foi possível entrar na sala ${payload.code}: $e',
      );
    }
  }

  void _scheduleRoomPush({
    bool fullReset = false,
    bool immediate = false,
    void Function(_PendingRoomChanges pending)? record,
  }) {
    if (_applyingRemote || _roomCode == null || _roomServerUrl == null) return;
    final store = widget.store;
    if (store == null) return;
    if (fullReset) {
      _pendingRoomChanges.clear();
      _pendingRoomChanges.fullReset = true;
    } else if (!_pendingRoomChanges.fullReset) {
      record?.call(_pendingRoomChanges);
    }
    _localMutationSeq++;
    _roomPushDebounce?.cancel();
    _roomPushRetryTimer?.cancel();
    _roomPushRetryTimer = null;
    if (immediate) {
      unawaited(_flushRoomPush());
      return;
    }
    _roomPushDebounce = Timer(const Duration(milliseconds: 280), () {
      unawaited(_flushRoomPush());
    });
  }

  void _applyAuthoritativeWithPending(MatchRoomSnapshot snap) {
    if (_pendingRoomChanges.fullReset) return;
    final overlayPatch = _pendingRoomChanges.toPatchJson();
    if (overlayPatch == null) {
      if (!_isRoomStateEquivalent(snap.state)) {
        _applyRoomState(snap.state);
      }
      return;
    }
    try {
      final merged = applyRoomStatePatch(snap.state, overlayPatch);
      if (!_isRoomStateEquivalent(merged)) {
        _applyRoomState(merged);
      }
    } catch (_) {
      if (!_isRoomStateEquivalent(snap.state)) {
        _applyRoomState(snap.state);
      }
    }
  }

  void _handleRemoteRoomSnapshot(MatchRoomSnapshot snap) {
    if (!mounted || _roomCode != snap.code) return;
    if (_roomPushInFlight) {
      final existing = _deferredRemoteSnap;
      if (existing == null || snap.version > existing.version) {
        _deferredRemoteSnap = snap;
      }
      return;
    }
    if (snap.version <= _roomVersion) return;
    _roomVersion = snap.version;
    _applyAuthoritativeWithPending(snap);
  }

  Future<void> _flushRoomPush() async {
    if (_roomPushInFlight) return;
    final serverUrl = _roomServerUrl;
    final roomCode = _roomCode;
    final store = widget.store;
    if (!mounted || serverUrl == null || roomCode == null || store == null) {
      return;
    }
    if (_pendingRoomChanges.isEmpty) return;

    _roomPushRetryTimer?.cancel();
    _roomPushRetryTimer = null;
    final batch = _pendingRoomChanges.takeSnapshot();
    final patchJson = batch.toPatchJson();
    final shouldPut =
        batch.fullReset || !_roomSupportsPatch || patchJson == null;

    _roomPushInFlight = true;
    try {
      final client = _makeSyncClient(store);
      final session = await client.loadSession();
      if (!mounted || _roomCode != roomCode) return;

      MatchRoomSnapshot snap;
      if (shouldPut) {
        snap = await client.updateMatchRoom(
          serverUrl,
          roomCode,
          _exportRoomState(),
          session: session,
          roomToken: _roomToken,
        );
      } else {
        try {
          snap = await client.patchMatchRoom(
            serverUrl,
            roomCode,
            patchJson,
            session: session,
            roomToken: _roomToken,
          );
        } on SyncException catch (e) {
          if (e.statusCode == 404 ||
              e.statusCode == 405 ||
              e.statusCode == 501) {
            _roomSupportsPatch = false;
            snap = await client.updateMatchRoom(
              serverUrl,
              roomCode,
              _exportRoomState(),
              session: session,
              roomToken: _roomToken,
            );
          } else {
            rethrow;
          }
        }
      }

      if (!mounted || _roomCode != roomCode) return;
      _roomPushRetryCount = 0;
      _roomPushRetryTimer?.cancel();
      _roomPushRetryTimer = null;
      if (_roomLastSyncFailed) {
        setState(() => _roomLastSyncFailed = false);
      }
      final deferred = _deferredRemoteSnap;
      _deferredRemoteSnap = null;
      final authoritative =
          (deferred != null && deferred.version > snap.version)
          ? deferred
          : snap;
      if (authoritative.version > _roomVersion) {
        _roomVersion = authoritative.version;
      }
      _applyAuthoritativeWithPending(authoritative);
    } catch (err) {
      final isPermanentClientError =
          err is SyncException &&
          (err.statusCode == 400 ||
              err.statusCode == 401 ||
              err.statusCode == 403 ||
              err.statusCode == 404);
      final deferred = _deferredRemoteSnap;
      _deferredRemoteSnap = null;
      if (!isPermanentClientError) {
        _pendingRoomChanges.restoreFailedBatch(batch);
        if (mounted && _roomCode == roomCode) {
          if (deferred != null && deferred.version > _roomVersion) {
            _roomVersion = deferred.version;
            _applyAuthoritativeWithPending(deferred);
          }
          if (!_roomLastSyncFailed) {
            setState(() => _roomLastSyncFailed = true);
          }
          final delaySec = 1 << _roomPushRetryCount.clamp(0, 3);
          _roomPushRetryCount++;
          if (!(_roomPushRetryTimer?.isActive ?? false)) {
            _roomPushRetryTimer = Timer(Duration(seconds: delaySec), () {
              _roomPushRetryTimer = null;
              if (mounted && _roomCode == roomCode) {
                unawaited(_flushRoomPush());
              }
            });
          }
        }
      } else if (mounted &&
          _roomCode == roomCode &&
          deferred != null &&
          deferred.version > _roomVersion) {
        _roomVersion = deferred.version;
        _applyAuthoritativeWithPending(deferred);
      }
    } finally {
      _roomPushInFlight = false;
      if (mounted &&
          _roomCode == roomCode &&
          !_pendingRoomChanges.isEmpty &&
          !(_roomPushDebounce?.isActive ?? false) &&
          !(_roomPushRetryTimer?.isActive ?? false)) {
        unawaited(_flushRoomPush());
      }
    }
  }

  void _startRoomSync() {
    _roomSupportsSse = true;
    _roomSupportsPatch = true;
    _sseConnected = false;
    _roomPushRetryCount = 0;
    _roomLastSyncFailed = false;
    _sseReconnectAttempts = 0;
    _roomPollTimer?.cancel();
    _roomPollTimer = null;
    _roomSseReconnectTimer?.cancel();
    _roomSseReconnectTimer = null;
    _roomPushRetryTimer?.cancel();
    _roomPushRetryTimer = null;
    _startRoomSse();
  }

  void _startRoomSse() {
    _roomSseReconnectTimer?.cancel();
    _roomSseReconnectTimer = null;
    unawaited(_roomSseSub?.cancel());
    _roomSseSub = null;

    final serverUrl = _roomServerUrl;
    final roomCode = _roomCode;
    final roomToken = _roomToken;
    final store = widget.store;
    if (!mounted ||
        serverUrl == null ||
        roomCode == null ||
        store == null ||
        !_roomSupportsSse) {
      _startRoomPolling();
      return;
    }

    final client = _makeSyncClient(store);
    _roomSseSub = client
        .subscribeMatchRoomEvents(serverUrl, roomCode, roomToken: roomToken)
        .listen(
          (snap) {
            if (!mounted || _roomCode != roomCode) return;
            _sseReconnectAttempts = 0;
            final shouldClearSyncFailed =
                _roomLastSyncFailed && _pendingRoomChanges.isEmpty;
            if (!_sseConnected || shouldClearSyncFailed) {
              setState(() {
                _sseConnected = true;
                if (shouldClearSyncFailed) {
                  _roomLastSyncFailed = false;
                }
              });
              _roomPollTimer?.cancel();
              _roomPollTimer = null;
            }
            _handleRemoteRoomSnapshot(snap);
          },
          onError: (Object err) {
            if (!mounted || _roomCode != roomCode) return;
            if (err is SyncException &&
                (err.statusCode == 401 ||
                    err.statusCode == 403 ||
                    err.statusCode == 404 ||
                    err.statusCode == 405 ||
                    err.statusCode == 501)) {
              _roomSupportsSse = false;
            }
            _handleSseDisconnected(roomCode);
          },
          onDone: () {
            if (!mounted || _roomCode != roomCode) return;
            _handleSseDisconnected(roomCode);
          },
          cancelOnError: true,
        );
  }

  void _handleSseDisconnected(String roomCode) {
    if (!mounted || _roomCode != roomCode) return;
    if (_sseConnected) {
      setState(() => _sseConnected = false);
    }
    _startRoomPolling();
    if (_roomSupportsSse && !(_roomSseReconnectTimer?.isActive ?? false)) {
      final delaySec = (3 * (1 << _sseReconnectAttempts.clamp(0, 3))).clamp(
        3,
        24,
      );
      _sseReconnectAttempts++;
      _roomSseReconnectTimer = Timer(Duration(seconds: delaySec), () {
        if (mounted && _roomCode == roomCode && !_sseConnected) {
          _startRoomSse();
        }
      });
    }
  }

  Future<void> _pollRoomOnce() async {
    if (_roomPollInFlight) return;
    final serverUrl = _roomServerUrl;
    final roomCode = _roomCode;
    if (!mounted || roomCode == null || serverUrl == null) return;
    final store = widget.store;
    if (store == null) return;
    final seqBefore = _localMutationSeq;
    _roomPollInFlight = true;
    try {
      final client = _makeSyncClient(store);
      final snap = await client.fetchMatchRoom(
        serverUrl,
        roomCode,
        roomToken: _roomToken,
      );
      if (!mounted || _roomCode != roomCode) return;
      if (_roomPushInFlight ||
          seqBefore != _localMutationSeq ||
          (_roomPushDebounce?.isActive ?? false) ||
          _pendingRoomChanges.fullReset) {
        return;
      }
      if (snap.version > _roomVersion) {
        _roomVersion = snap.version;
        _applyAuthoritativeWithPending(snap);
      }
      if (_roomLastSyncFailed && _pendingRoomChanges.isEmpty) {
        setState(() => _roomLastSyncFailed = false);
      }
    } catch (_) {
    } finally {
      _roomPollInFlight = false;
    }
  }

  void _startRoomPolling() {
    if (_roomPollTimer?.isActive ?? false) return;
    _roomPollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (_sseConnected) return;
      unawaited(_pollRoomOnce());
    });
  }

  bool _isLethal(_PlayerState p) {
    final maxCmdr = [
      ...p.commanderDamage.values,
      ...p.partnerDamage.values,
    ].fold<int>(0, (a, b) => a > b ? a : b);
    return p.life <= 0 || p.poison >= 10 || maxCmdr >= 21;
  }

  void _checkAutoMatchEnd() {
    if (_promptedEnd || widget.store == null) return;
    final alive = [
      for (var i = 0; i < _players.length; i++)
        if (!_isLethal(_players[i])) i,
    ];
    if (alive.length == 1 && _players.length >= 2) {
      _promptedEnd = true;
      final isGuestInRoom = _roomCode != null && !_isRoomHost;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (isGuestInRoom) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              duration: Duration(seconds: 4),
              content: Text(
                'Partida finalizada! Aguardando o host reportar o resultado.',
              ),
            ),
          );
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 6),
            content: Text(
              'Partida finalizada! ${_players[alive.single].name} venceu. Deseja salvar?',
            ),
            action: SnackBarAction(
              label: 'Salvar partida',
              onPressed: () => _openSaveMatchSheet(suggestedWinner: alive.single),
            ),
          ),
        );
      });
    }
  }

  Future<void> _openSaveMatchSheet({int? suggestedWinner}) async {
    if (_roomCode != null && !_isRoomHost) return;
    final store = widget.store;
    if (store == null) return;
    final decks = await store.decks();
    if (!mounted) return;

    var winnerIndex = suggestedWinner ?? 0;
    var winType = WinType.combat;
    final selfIdx = _roomCode != null
        ? _mySeatIndex.clamp(0, _players.length - 1)
        : 0;
    final linkedDeckId = _linkedDeckByPlayer[selfIdx];
    final explicitNoDeck = _explicitNoDeckPlayers.contains(selfIdx);
    final linkedDeck = linkedDeckId == null
        ? null
        : decks.where((d) => d.id == linkedDeckId).firstOrNull;
    Deck? selectedDeck =
        linkedDeck ?? (explicitNoDeck ? null : decks.firstOrNull);
    final notes = TextEditingController(text: _matchNotes);
    final commanderCtrls = [
      for (var i = 0; i < _players.length; i++)
        TextEditingController(text: _players[i].commanderName ?? ''),
    ];
    var saving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _ControllerScope(
        onDispose: () {
          notes.dispose();
          for (final c in commanderCtrls) {
            c.dispose();
          }
        },
        builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Salvar partida no histórico',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<int>(
                    initialValue: winnerIndex,
                    decoration: const InputDecoration(labelText: 'Vencedor'),
                    items: [
                      for (var i = 0; i < _players.length; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(_players[i].name),
                        ),
                    ],
                    onChanged: (v) => update(() => winnerIndex = v!),
                  ),
                  const SizedBox(height: 10),
                  const Text('Tipo de vitória'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final wt in WinType.values)
                        ChoiceChip(
                          label: Text(wt.label),
                          selected: winType == wt,
                          onSelected: (_) => update(() => winType = wt),
                        ),
                    ],
                  ),
                  if (decks.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int?>(
                      initialValue: selectedDeck?.id,
                      decoration: const InputDecoration(
                        labelText: 'Seu deck (salva edição vinculada)',
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text('Não vincular deck'),
                        ),
                        for (final d in decks)
                          DropdownMenuItem<int?>(
                            value: d.id,
                            child: Text(d.name),
                          ),
                      ],
                      onChanged: (id) => update(
                        () => selectedDeck = id == null
                            ? null
                            : decks.firstWhere((d) => d.id == id),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (var i = 0; i < _players.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: TextField(
                        controller: commanderCtrls[i],
                        decoration: InputDecoration(
                          labelText: 'Comandante de ${_players[i].name} (opcional)',
                          isDense: true,
                        ),
                      ),
                    ),
                  TextField(
                    controller: notes,
                    decoration: const InputDecoration(
                      labelText: 'Nota da partida (opcional)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  FilledButton(
                    onPressed: saving
                        ? null
                        : () async {
                            update(() => saving = true);
                            final rev = selectedDeck == null
                                ? null
                                : await store.ensureDeckRevision(
                                    selectedDeck!.id!,
                                  );
                            final now = DateTime.now().toUtc();
                            final duration = now
                                .difference(_matchStartedAt)
                                .inSeconds
                                .clamp(0, 86400);
                            final selfIdx = _roomCode != null
                                ? _mySeatIndex.clamp(0, _players.length - 1)
                                : 0;
                            final savedMatch = await store.saveMatch(
                              MatchRecord(
                                deckId: selectedDeck?.id,
                                revisionId: rev?.id,
                                playedAt: now,
                                durationSeconds: duration,
                                winnerName: winType == WinType.draw
                                    ? ''
                                    : _players[winnerIndex].name,
                                winType: winType,
                                playerCount: _players.length,
                                participants: [
                                  for (var i = 0; i < _players.length; i++)
                                    MatchParticipant(
                                      name: _players[i].name,
                                      commander: commanderCtrls[i].text.trim(),
                                      deckName: (i == selfIdx && selectedDeck != null)
                                          ? selectedDeck!.name
                                          : (_linkedDeckNameByPlayer[i] ??
                                              _players[i].deckName ??
                                              ''),
                                      isWinner: winType != WinType.draw &&
                                          i == winnerIndex,
                                      isSelf: i == selfIdx,
                                    ),
                                ],
                                notes: notes.text.trim(),
                                updatedAt: now,
                              ),
                            );
                            final linkedCards = selectedDeck?.id == null
                                ? null
                                : await store.deckCards(selectedDeck!.id!);
                            final matched = checkMatchAchievements(
                              savedMatch,
                              deck: selectedDeck,
                              deckCards: linkedCards,
                            );
                            var newlyUnlockedPakal = false;
                            for (final achievement in matched) {
                              final unlockedNow = await store.unlockAchievement(
                                achievement.id,
                              );
                              if (unlockedNow &&
                                  achievement.id ==
                                      AchievementCatalog.pakalId) {
                                newlyUnlockedPakal = true;
                              }
                            }
                            await syncProgressAchievements(store);
                            if (context.mounted) {
                              Navigator.pop(context);
                            }
                            if (!mounted) return;
                            if (_roomCode != null && _isRoomHost) {
                              final reportedJson = savedMatch.toJson();
                              final reportedAtMs = savedMatch.playedAt
                                  .toUtc()
                                  .millisecondsSinceEpoch;
                              setState(() {
                                _reportedMatch = reportedJson;
                                _lastImportedMatchAt = reportedAtMs;
                              });
                              _scheduleRoomPush(
                                immediate: true,
                                record: (p) => p.reportedMatch = reportedJson,
                              );
                            }
                            _showBanner('Partida salva no histórico!');
                            if (matched.isNotEmpty) {
                              setState(() {
                                _unlockedAchievementIds = {
                                  ..._unlockedAchievementIds,
                                  for (final a in matched) a.id,
                                };
                                if (matched.any(
                                  (a) => a.id == AchievementCatalog.pakalId,
                                )) {
                                  _pakalUnlocked = true;
                                  _pinnedAchievementId ??=
                                      AchievementCatalog.pakalId;
                                }
                              });
                            }
                            if (newlyUnlockedPakal) {
                              unawaited(AchievementAudio.playPakal());
                              await _showPakalUnlockedDialog();
                            }
                          },
                    child: const Text('Salvar partida'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }

  Future<void> _showPakalUnlockedDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: AppTheme.accent, width: 1.8),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              AchievementCatalog.pakal.medalAsset,
              width: 128,
              height: 128,
              filterQuality: FilterQuality.medium,
            ),
            const SizedBox(height: 12),
            Text(
              AchievementCatalog.pakal.title,
              textAlign: TextAlign.center,
              style: Theme.of(ctx).textTheme.headlineMedium?.copyWith(
                color: AppTheme.accent,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Você desbloqueou o botão PAKAL!!! no Contador de Vida multiplayer!',
              textAlign: TextAlign.center,
              style: Theme.of(
                ctx,
              ).textTheme.bodyMedium?.copyWith(color: AppTheme.foreground),
            ),
          ],
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () => unawaited(AchievementAudio.playPakal()),
            icon: const Icon(Icons.volume_up_rounded, size: 18),
            label: const Text('Tocar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Incrível!'),
          ),
        ],
      ),
    );
  }

  AchievementDefinition? get _effectivePinnedAchievement {
    final pinnedId = _pinnedAchievementId;
    if (pinnedId != null && _unlockedAchievementIds.contains(pinnedId)) {
      final found = AchievementCatalog.byId(pinnedId);
      if (found != null) return found;
    }
    if (_pakalUnlocked) {
      return AchievementCatalog.pakal;
    }
    for (final a in AchievementCatalog.all) {
      if (_unlockedAchievementIds.contains(a.id)) {
        return a;
      }
    }
    return null;
  }

  Future<void> _openPinnedAchievementPicker() async {
    final unlocked = [
      for (final a in AchievementCatalog.all)
        if (_unlockedAchievementIds.contains(a.id)) a,
    ];
    if (unlocked.isEmpty) return;
    final currentId = _effectivePinnedAchievement?.id;
    final chosen = await showDialog<AchievementDefinition>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Escolher conquista no botão'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: unlocked.length,
            itemBuilder: (_, idx) {
              final achievement = unlocked[idx];
              final selected = achievement.id == currentId;
              return ListTile(
                leading: achievement.id == AchievementCatalog.pakalId
                    ? const Text('🐔', style: TextStyle(fontSize: 22))
                    : Icon(
                        Icons.emoji_events_outlined,
                        color: selected ? AppTheme.accent : null,
                      ),
                title: Text(achievement.title),
                subtitle: Text(
                  achievement.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: selected
                    ? Icon(Icons.check_circle, color: AppTheme.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, achievement),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _pinnedAchievementId = chosen.id);
    final store = widget.store;
    if (store != null) {
      await store.writeCache(
        _pinnedAchievementCacheKey,
        CacheEntry(chosen.id, DateTime.utc(2099)),
      );
    }
  }

  void _triggerPakalSound() {
    final pinned = _effectivePinnedAchievement ?? AchievementCatalog.pakal;
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    final nextSeq =
        (_lastHandledSoundSeq != null && nowMs <= _lastHandledSoundSeq!)
        ? _lastHandledSoundSeq! + 1
        : nowMs;
    final senderIdx = _players.isEmpty
        ? 0
        : _mySeatIndex.clamp(0, _players.length - 1);
    final rawBy = _players.isEmpty
        ? 'Jogador'
        : _players[senderIdx].name.trim();
    final senderName = rawBy.isEmpty
        ? 'Jogador'
        : (rawBy.length > 24 ? rawBy.substring(0, 24) : rawBy);
    final event = <String, dynamic>{
      'id': pinned.id,
      'seq': nextSeq,
      'by': senderName,
    };
    setState(() {
      _lastHandledSoundSeq = nextSeq;
      _roomSoundEvent = event;
    });
    unawaited(AchievementAudio.playAsset(pinned.soundAsset));
    _scheduleRoomPush(
      immediate: true,
      record: (p) => p.soundEvent = event,
    );
  }

  Future<void> _animateFirstPlayer() async {
    if (_rollingFirst) return;
    setState(() {
      _rollingFirst = true;
      _startingPlayer = null;
    });
    final winner = _random.nextInt(_playerCount);
    final totalSteps = 12 + _random.nextInt(5);
    var current = _random.nextInt(_playerCount);
    for (var step = 0; step < totalSteps; step++) {
      if (!mounted || !_rollingFirst) return;
      current = (step == totalSteps - 1) ? winner : (current + 1) % _playerCount;
      setState(() => _rouletteIndex = current);
      final delayMs = 55 + (step * step * 1.4).round();
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    if (!mounted) return;
    setState(() {
      _rouletteIndex = null;
      _startingPlayer = winner;
      _rollingFirst = false;
    });
    final label = '${_players[winner].name} começa jogando!';
    _showBanner(label);
    _emitTableEvent(
      'first',
      label,
      updateStartingPlayer: true,
      startingPlayer: winner,
    );
  }

  String get _shortLayoutLabel => switch (_layoutMode) {
        TableLayoutMode.opposed => '180°',
        TableLayoutMode.sameSide => '0°',
        TableLayoutMode.allTop => 'Topo',
        TableLayoutMode.allLeft => 'Esq.',
        TableLayoutMode.allRight => 'Dir.',
        TableLayoutMode.aroundTable => 'Redonda',
      };

  Future<void> _openDiceAndTools() async {
    final actions = <_DiceMenuAction>[
      const _DiceMenuAction(
        id: 'first',
        label: '1º Jogador',
        badge: 'Sortear',
        asset: 'assets/icons/life_menu/first_player.png',
      ),
      const _DiceMenuAction(
        id: 'd20',
        label: 'Rolar D20',
        badge: '1–20',
        asset: 'assets/icons/life_menu/d20.png',
      ),
      const _DiceMenuAction(
        id: 'coin',
        label: 'Moeda',
        badge: 'Cara/Coroa',
        asset: 'assets/icons/life_menu/coin.png',
      ),
      _DiceMenuAction(
        id: 'players',
        label: 'Jogadores',
        badge: '$_playerCount na mesa',
        asset: 'assets/icons/life_menu/players.png',
      ),
      _DiceMenuAction(
        id: 'layout',
        label: 'Layout',
        badge: _shortLayoutLabel,
        asset: 'assets/icons/life_menu/layout.png',
      ),
      _DiceMenuAction(
        id: 'life',
        label: 'Vida Inicial',
        badge: '$_startingLife pts',
        asset: 'assets/icons/life_menu/life.png',
      ),
      const _DiceMenuAction(
        id: 'reset',
        label: 'Reiniciar',
        badge: 'Nova mesa',
        asset: 'assets/icons/life_menu/reset.png',
      ),
      _DiceMenuAction(
        id: 'log',
        label: 'Log da Mesa',
        badge: _matchEventsLog.isEmpty
            ? 'Vazio'
            : '${_matchEventsLog.length} eventos',
        icon: Icons.history_rounded,
      ),
      if (widget.store != null)
        _DiceMenuAction(
          id: 'room',
          label: 'Sala Ao Vivo',
          badge: _roomCode ?? 'Criar/Entrar',
          asset: 'assets/icons/life_menu/room.png',
          active: _roomCode != null,
        ),
      if (widget.store != null)
        _DiceMenuAction(
          id: 'save_match',
          label: (_roomCode != null && !_isRoomHost)
              ? 'Aguardando host'
              : 'Salvar',
          badge: (_roomCode != null && !_isRoomHost)
              ? 'Somente host'
              : 'Histórico',
          asset: 'assets/icons/life_menu/save_match.png',
          enabled: _roomCode == null || _isRoomHost,
        ),
      if (_pakalUnlocked)
        const _DiceMenuAction(
          id: 'pakal',
          label: 'PAKAL!!!',
          badge: '🐔 Som',
          asset: 'assets/icons/achievements/pakal_medal.png',
          active: true,
        ),
    ];

    final result = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (context) => Dialog(
        backgroundColor: AppTheme.background,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(
            color: AppTheme.accent.withValues(alpha: 0.35),
            width: 1.2,
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Icon(Icons.casino, color: AppTheme.accent, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ferramentas da Mesa',
                        style: Theme.of(context).textTheme.titleMedium?.copyWith(
                              color: AppTheme.foreground,
                              letterSpacing: 0.4,
                            ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Fechar',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    child: GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: actions.length,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 0.92,
                      ),
                      itemBuilder: (context, idx) {
                        final action = actions[idx];
                        return _DiceMenuTile(
                          action: action,
                          onTap: action.enabled
                              ? () => Navigator.pop(context, action.id)
                              : null,
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;

    switch (result) {
      case 'first':
        await _animateFirstPlayer();
      case 'd20':
        final roll = _random.nextInt(20) + 1;
        final label = _roomCode != null
            ? '${_localActorName()} rolou D20: $roll'
            : 'D20: $roll';
        _showBanner(label);
        _emitTableEvent('d20', label);
      case 'coin':
        await _animateCoinFlip();
      case 'players':
        await _pickPlayerCount();
      case 'layout':
        await _pickLayoutMode();
      case 'life':
        setState(() {
          _startingLife = switch (_startingLife) {
            40 => 20,
            20 => 30,
            _ => 40,
          };
          _resetGame();
        });
        _appendMatchLog('Mesa reiniciada (vida inicial $_startingLife)');
        _scheduleRoomPush(fullReset: true);
      case 'reset':
        _resetGame();
        _appendMatchLog('Mesa reiniciada (vida inicial $_startingLife)');
        _scheduleRoomPush(fullReset: true);
      case 'log':
        await _openMatchLogSheet();
      case 'room':
        await _openMultiplayerRoomDialog();
      case 'save_match':
        await _openSaveMatchSheet();
      case 'pakal':
        _triggerPakalSound();
    }
  }

  String _formatLogTime(DateTime dt) {
    final local = dt.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Future<void> _openMatchLogSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        key: const Key('life-counter-match-log-sheet'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.history_rounded,
                    color: AppTheme.accent,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Log da Mesa',
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                  if (_matchEventsLog.isNotEmpty)
                    Text(
                      '${_matchEventsLog.length} eventos',
                      style: const TextStyle(
                        color: AppTheme.muted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_matchEventsLog.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Text(
                    'Nenhuma alteração registrada nesta partida ainda.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.muted, fontSize: 13),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.55,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _matchEventsLog.length,
                    separatorBuilder: (_, __) => const Divider(height: 10),
                    itemBuilder: (_, idx) {
                      final entry = _matchEventsLog[idx];
                      return Text(
                        '${_formatLogTime(entry.at)} · ${entry.summary}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.foreground,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmResetGame() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surface,
        title: const Text('Reiniciar mesa?'),
        content: const Text(
          'Zerar os pontos de vida, veneno e dano de comandante de todos os jogadores?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reiniciar'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      _resetGame();
      _appendMatchLog('Mesa reiniciada (vida inicial $_startingLife)');
      _scheduleRoomPush(fullReset: true);
    }
  }

  Future<void> _openMultiplayerRoomDialog({
    RoomQrPayload? initialJoinPayload,
  }) async {
    final store = widget.store;
    if (store == null) return;
    final client = _makeSyncClient(store);
    final defaultServer = SyncClient.defaultServerUrl;
    final serverCtrl = TextEditingController(
      text: initialJoinPayload?.serverUrl?.trim().isNotEmpty == true
          ? initialJoinPayload!.serverUrl!.trim()
          : (_roomServerUrl ?? defaultServer),
    );
    final codeCtrl = TextEditingController(
      text: initialJoinPayload?.code ?? '',
    );
    final tokenCtrl = TextEditingController(
      text: initialJoinPayload?.token ?? '',
    );
    final nameCtrl = TextEditingController(text: _guestName ?? '');
    SyncSession? session;
    var sessionLoaded = false;
    var dialogOpen = true;
    var nameEdited = false;
    int? preferredSeat;
    void Function(VoidCallback)? updateModal;
    String? errorMsg;
    String? infoNote;
    bool busy = false;
    bool localWifiMode = false;
    bool showTokenField =
        initialJoinPayload?.token != null &&
        initialJoinPayload!.token!.isNotEmpty;

    unawaited(() async {
      if (_companionPrefsFuture != null && !_companionPrefsLoaded) {
        await _companionPrefsFuture;
      }
      _prefetchedSession = null;
      _prefetchedSessionLoaded = false;
      final loaded = await client.loadSession().catchError((_) => null);
      final cachedGuest =
          loaded == null ? await _loadCachedGuestName(store) : null;
      if (!dialogOpen) return;
      void applyLoaded() {
        session = loaded;
        sessionLoaded = true;
        if (loaded != null &&
            loaded.serverUrl.isNotEmpty &&
            initialJoinPayload?.serverUrl == null &&
            _roomServerUrl == null &&
            serverCtrl.text == defaultServer) {
          serverCtrl.text = loaded.serverUrl;
        }
        if (!nameEdited) {
          if (loaded != null && loaded.username.trim().isNotEmpty) {
            nameCtrl.text = loaded.username.trim();
          } else if (nameCtrl.text.isEmpty &&
              cachedGuest != null &&
              cachedGuest.isNotEmpty) {
            nameCtrl.text = cachedGuest;
          }
        }
      }

      if (updateModal != null) {
        updateModal!(applyLoaded);
      } else {
        applyLoaded();
      }
    }());

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ControllerScope(
        onDispose: () {
          dialogOpen = false;
          updateModal = null;
          serverCtrl.dispose();
          codeCtrl.dispose();
          tokenCtrl.dispose();
          nameCtrl.dispose();
        },
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setModalState) {
            updateModal = setModalState;
            Future<void> joinRoom({String? tokenOverride}) async {
              final rawInput = codeCtrl.text.trim();
              final parsedInput = RoomQrCodec.parse(rawInput);
              final code = (parsedInput?.code ?? rawInput).toUpperCase();
              if (parsedInput?.serverUrl != null &&
                  parsedInput!.serverUrl!.isNotEmpty) {
                serverCtrl.text = parsedInput.serverUrl!;
              }
              final manualToken = tokenCtrl.text.trim();
              final token = tokenOverride ??
                  parsedInput?.token ??
                  (manualToken.isEmpty ? null : manualToken);
              if (token != null && token.isNotEmpty && tokenCtrl.text != token) {
                tokenCtrl.text = token;
              }
              if (code.length < 4) {
                setModalState(() => errorMsg = 'Informe o código da sala.');
                return;
              }
              setModalState(() {
                busy = true;
                errorMsg = null;
                infoNote = null;
              });
              try {
                await _connectToExistingRoom(
                  client: client,
                  serverUrl: serverCtrl.text,
                  code: code,
                  token: token,
                  playerName: nameCtrl.text.trim(),
                  preferredSeat: preferredSeat,
                  sessionOverride: session,
                  sessionAlreadyLoaded: sessionLoaded,
                );
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (!ctx.mounted) return;
                final isAuthError =
                    e is SyncException && e.statusCode == 401;
                setModalState(() {
                  busy = false;
                  if (isAuthError) {
                    showTokenField = true;
                    errorMsg =
                        'Sala protegida por token. Escaneie o QR Code ou informe o token.';
                  } else {
                    errorMsg = e is SyncException ? e.message : e.toString();
                  }
                });
              }
            }

            Future<void> scanQrAndJoin() async {
              final scanned = await Navigator.push<RoomQrPayload>(
                ctx,
                MaterialPageRoute(
                  builder: (_) => const RoomQrScannerScreen(),
                ),
              );
              if (scanned == null || !ctx.mounted || !mounted) return;
              if (scanned.serverUrl != null && scanned.serverUrl!.isNotEmpty) {
                serverCtrl.text = scanned.serverUrl!;
              }
              codeCtrl.text = scanned.code;
              if (scanned.token != null && scanned.token!.isNotEmpty) {
                tokenCtrl.text = scanned.token!;
              }
              await joinRoom(tokenOverride: scanned.token);
            }

            Future<({String clientId, String displayName, SyncSession? session})>
            prepareCreatorSeat() async {
              final loadedSession = sessionLoaded
                  ? session
                  : await client.loadSession().catchError((_) => null);
              final clientId = await _resolveClientId(
                store,
                loadedSession,
                persistNow: false,
              );
              final typed = nameCtrl.text.trim();
              final rawDisplay = typed.isNotEmpty
                  ? typed
                  : (loadedSession?.username.trim() ?? '');
              final displayName = rawDisplay.length > 24
                  ? rawDisplay.substring(0, 24)
                  : rawDisplay;
              if (loadedSession == null && displayName.isNotEmpty) {
                await _saveGuestName(store, displayName, persistNow: false);
              }
              if (mounted) {
                setState(() {
                  _myClientId = clientId;
                  _mySeatIndex = 0;
                  for (var i = 0; i < _players.length; i++) {
                    if (i == 0) {
                      _players[i].claimedBy = clientId;
                      if (displayName.isNotEmpty) {
                        _players[i].name = displayName;
                      }
                    } else {
                      _players[i].claimedBy = null;
                    }
                  }
                });
              }
              return (
                clientId: clientId,
                displayName: displayName,
                session: loadedSession,
              );
            }

            Future<void> persistCreatorIdentity(
              ({String clientId, String displayName, SyncSession? session})
              creator,
            ) async {
              if (creator.session == null && creator.displayName.isNotEmpty) {
                await _saveGuestName(store, creator.displayName);
              }
              if (creator.session == null && !_clientIdPersisted) {
                await _persistClientId(store, creator.clientId);
              }
            }

            Future<void> startLocalHost() async {
              setModalState(() {
                busy = true;
                errorMsg = null;
                infoNote = null;
              });
              try {
                await _leaveRoom(clearState: false);
                await _clearActiveRoomCache();
                final creator = await prepareCreatorSeat();
                final host =
                    (widget.localRoomHostFactory ?? LocalMatchRoomHost.new)();
                final info = await host.start(
                  initialState: _exportRoomState(),
                  updatedBy: creator.displayName.isNotEmpty
                      ? creator.displayName
                      : (creator.session?.username ?? 'Host'),
                );
                if (!mounted) {
                  await host.stop();
                  return;
                }
                _localRoomHost = host;
                setState(() {
                  _roomServerUrl = info.serverUrl;
                  _roomCode = info.code;
                  _roomToken = info.token;
                  _isLocalHost = true;
                  _isRoomHost = true;
                  _promptedEnd = false;
                  _roomVersion = host.version;
                  _focusedMultiplayerView = true;
                  _focusedPlayerIndex = null;
                  _peekingPlayerIndex = null;
                  _pendingReconnectRoom = null;
                  _reconnectBusy = false;
                  _reconnectDismissed = false;
                });
                _startRoomSync();
                if (ctx.mounted) {
                  setModalState(() {
                    busy = false;
                    if (info.isLoopbackFallback) {
                      infoNote =
                          'Nenhum IP Wi-Fi detectado; sala ativa apenas em 127.0.0.1.';
                    }
                  });
                }
                _showBanner('Host local ativo: ${info.code}');
                await persistCreatorIdentity(creator);
              } catch (e) {
                if (!ctx.mounted) return;
                setModalState(() {
                  busy = false;
                  errorMsg = e.toString();
                });
              }
            }

            final canLocalHost = LocalMatchRoomHost.isSupported;
            final activeServer = _roomServerUrl ?? serverCtrl.text.trim();
            final hasToken = _roomToken != null && _roomToken!.isNotEmpty;
            final qrPayload = _roomCode == null
                ? ''
                : RoomQrCodec.encode(
                    RoomQrPayload(
                      serverUrl: activeServer,
                      code: _roomCode!,
                      token: _roomToken,
                    ),
                  );

            return Dialog(
              backgroundColor: AppTheme.surface,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 24,
                vertical: 24,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Sala Multiplayer',
                        style: Theme.of(ctx).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 14),
                      Flexible(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_roomCode != null && !busy) ...[
                                Text(
                                  'Conectado à sala: $_roomCode',
                                  style: const TextStyle(
                                    color: Colors.greenAccent,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                                if (_isLocalHost || hasToken) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.greenAccent.withValues(
                                        alpha: 0.12,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: Colors.greenAccent.withValues(
                                          alpha: 0.38,
                                        ),
                                      ),
                                    ),
                                    child: const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.lock_outline,
                                          size: 15,
                                          color: Colors.greenAccent,
                                        ),
                                        SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            'Sala protegida por token na Wi-Fi local',
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color: Colors.greenAccent,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                Center(
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: QrImageView(
                                      data: qrPayload,
                                      version: QrVersions.auto,
                                      size: 144,
                                      backgroundColor: Colors.white,
                                      semanticsLabel:
                                          'QR Code da sala $_roomCode',
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Escaneie o QR ou compartilhe o código $_roomCode com a mesa.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: AppTheme.muted,
                                    fontSize: 12.5,
                                  ),
                                ),
                                if (activeServer.isNotEmpty) ...[
                                  const SizedBox(height: 3),
                                  Text(
                                    activeServer,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: AppTheme.muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                OutlinedButton.icon(
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: _roomCode!),
                                    );
                                    if (mounted) {
                                      _showBanner('Código $_roomCode copiado!');
                                    }
                                  },
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(Icons.copy, size: 16),
                                  label: Text('Copiar código $_roomCode'),
                                ),
                                const SizedBox(height: 6),
                                if (hasToken)
                                  TextButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: qrPayload),
                                      );
                                      if (mounted) {
                                        _showBanner(
                                          'Link seguro da sala copiado!',
                                        );
                                      }
                                    },
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    icon: const Icon(Icons.link, size: 16),
                                    label: const Text('Copiar link com token'),
                                  )
                                else
                                  OutlinedButton.icon(
                                    onPressed: () async {
                                      await Clipboard.setData(
                                        ClipboardData(text: qrPayload),
                                      );
                                      if (mounted) {
                                        _showBanner(
                                          'Link da sala $_roomCode copiado!',
                                        );
                                      }
                                    },
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    icon: const Icon(Icons.link, size: 16),
                                    label: const Text('Copiar link da sala'),
                                  ),
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.background.withValues(
                                      alpha: 0.45,
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.people_outline,
                                            size: 15,
                                            color: AppTheme.accent,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Vagas (${_players.where((p) => p.claimedBy?.trim().isNotEmpty ?? false).length}/${_players.length} ocupadas)',
                                              style: const TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: AppTheme.foreground,
                                              ),
                                            ),
                                          ),
                                          if (_isRoomHost)
                                            TextButton.icon(
                                              onPressed: () async {
                                                await _pickMySeat();
                                                if (ctx.mounted) {
                                                  setModalState(() {});
                                                }
                                              },
                                              style: TextButton.styleFrom(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2,
                                                    ),
                                              ),
                                              icon: const Icon(
                                                Icons.manage_accounts_outlined,
                                                size: 15,
                                              ),
                                              label: const Text(
                                                'Gerenciar vagas',
                                                style: TextStyle(fontSize: 11.5),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 6,
                                        children: [
                                          for (var i = 0;
                                              i < _players.length;
                                              i++)
                                            Builder(
                                              builder: (_) {
                                                final p = _players[i];
                                                final claimed =
                                                    p.claimedBy
                                                        ?.trim()
                                                        .isNotEmpty ??
                                                    false;
                                                final isMine = i == _mySeatIndex;
                                                return Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: isMine
                                                        ? AppTheme.accent
                                                            .withValues(
                                                              alpha: 0.16,
                                                            )
                                                        : claimed
                                                        ? Colors.greenAccent
                                                            .withValues(
                                                              alpha: 0.12,
                                                            )
                                                        : Colors.white
                                                            .withValues(
                                                              alpha: 0.04,
                                                            ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          10,
                                                        ),
                                                    border: Border.all(
                                                      color: isMine
                                                          ? AppTheme.accent
                                                              .withValues(
                                                                alpha: 0.55,
                                                              )
                                                          : claimed
                                                          ? Colors.greenAccent
                                                              .withValues(
                                                                alpha: 0.4,
                                                              )
                                                          : Colors.white12,
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.circle,
                                                        size: 7,
                                                        color: isMine
                                                            ? AppTheme.accent
                                                            : claimed
                                                            ? Colors.greenAccent
                                                            : AppTheme.muted,
                                                      ),
                                                      const SizedBox(width: 5),
                                                      Text(
                                                        isMine
                                                            ? '${p.name} (Você)'
                                                            : claimed
                                                            ? p.name
                                                            : '${p.name} · Livre',
                                                        style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                          color: isMine
                                                              ? AppTheme.accent
                                                              : claimed
                                                              ? AppTheme
                                                                    .foreground
                                                              : AppTheme.muted,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                              },
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ] else ...[
                                Material(
                                  color: AppTheme.background.withValues(
                                    alpha: 0.45,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    side: BorderSide(
                                      color: localWifiMode
                                          ? Colors.greenAccent.withValues(
                                              alpha: 0.5,
                                            )
                                          : Colors.white12,
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: SwitchListTile.adaptive(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 2,
                                    ),
                                    secondary: Icon(
                                      Icons.wifi_tethering,
                                      color: !canLocalHost
                                          ? AppTheme.muted
                                          : localWifiMode
                                          ? Colors.greenAccent
                                          : AppTheme.accent,
                                    ),
                                    title: const Text(
                                      'Host local nesta Wi-Fi (sem CasaOS)',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      canLocalHost
                                          ? 'Este aparelho cria a sala na Wi-Fi local com token único.'
                                          : 'Indisponível na Web: use o app Android para hospedar na Wi-Fi.',
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    value: canLocalHost && localWifiMode,
                                    onChanged: (!canLocalHost || busy)
                                        ? null
                                        : (val) => setModalState(() {
                                            localWifiMode = val;
                                            errorMsg = null;
                                            infoNote = null;
                                          }),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                TextField(
                                  controller: nameCtrl,
                                  maxLength: 24,
                                  autofocus:
                                      initialJoinPayload != null &&
                                      session == null,
                                  decoration: InputDecoration(
                                    labelText: session != null
                                        ? 'Seu nome na mesa'
                                        : 'Nome (Entrar como convidado)',
                                    hintText: 'Ex: Seu nome',
                                  ),
                                  onChanged: (_) => nameEdited = true,
                                ),
                                const SizedBox(height: 8),
                                if (localWifiMode && canLocalHost) ...[
                                  const Text(
                                    'Ao iniciar, a sala roda em memória apenas durante esta partida e exige token exclusivo em cada requisição.',
                                    style: TextStyle(
                                      color: AppTheme.muted,
                                      fontSize: 12.5,
                                    ),
                                  ),
                                ] else ...[
                                  TextField(
                                    controller: serverCtrl,
                                    decoration: const InputDecoration(
                                      labelText:
                                          'Servidor Sync (ex: http://192.168.15.4:8090)',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  TextField(
                                    controller: codeCtrl,
                                    textCapitalization:
                                        TextCapitalization.characters,
                                    decoration: const InputDecoration(
                                      labelText: 'Código da sala (para entrar)',
                                      hintText: 'Ex: AB12CD',
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  DropdownButtonFormField<int?>(
                                    initialValue: preferredSeat,
                                    isExpanded: true,
                                    decoration: const InputDecoration(
                                      labelText: 'Vaga na mesa (ao entrar)',
                                    ),
                                    items: [
                                      const DropdownMenuItem<int?>(
                                        value: null,
                                        child: Text(
                                          'Automático (próxima vaga livre)',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      for (var i = 0; i < _playerCount; i++)
                                        DropdownMenuItem<int?>(
                                          value: i,
                                          child: Text('Jogador ${i + 1}'),
                                        ),
                                    ],
                                    onChanged: busy
                                        ? null
                                        : (val) => setModalState(
                                            () => preferredSeat = val,
                                          ),
                                  ),
                                  if (showTokenField) ...[
                                    const SizedBox(height: 12),
                                    TextField(
                                      controller: tokenCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Token da sala Wi-Fi',
                                        hintText: 'Preenchido pelo QR Code',
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: busy ? null : scanQrAndJoin,
                                    icon: const Icon(
                                      Icons.qr_code_scanner,
                                      size: 18,
                                    ),
                                    label: const Text('Escanear QR Code'),
                                  ),
                                ],
                              ],
                              if (infoNote != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  infoNote!,
                                  style: const TextStyle(
                                    color: AppTheme.accent,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                              if (errorMsg != null) ...[
                                const SizedBox(height: 10),
                                Text(
                                  errorMsg!,
                                  style: const TextStyle(
                                    color: Colors.redAccent,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      OverflowBar(
                        alignment: MainAxisAlignment.end,
                        spacing: 8,
                        overflowSpacing: 8,
                        children: [
                          if (_roomCode != null && !busy) ...[
                            TextButton(
                              onPressed: () {
                                unawaited(_leaveRoom());
                                Navigator.pop(ctx);
                              },
                              child: const Text('Sair da sala'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Fechar'),
                            ),
                          ] else if (localWifiMode && canLocalHost) ...[
                            TextButton(
                              onPressed: busy ? null : () => Navigator.pop(ctx),
                              child: const Text('Cancelar'),
                            ),
                            FilledButton.icon(
                              onPressed: busy ? null : startLocalHost,
                              icon: const Icon(Icons.wifi_tethering, size: 18),
                              label: const Text('Criar Sala Local'),
                            ),
                          ] else ...[
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () async {
                                      setModalState(() {
                                        busy = true;
                                        errorMsg = null;
                                      });
                                      try {
                                        final creator =
                                            await prepareCreatorSeat();
                                        final snap = await client.createMatchRoom(
                                          serverCtrl.text,
                                          _exportRoomState(),
                                          session: creator.session,
                                        );
                                        if (!mounted) return;
                                        await _leaveRoom(clearState: false);
                                        if (!mounted) return;
                                        setState(() {
                                          _roomServerUrl =
                                              serverCtrl.text.trim();
                                          _roomCode = snap.code;
                                          _roomToken = null;
                                          _isLocalHost = false;
                                          _isRoomHost = true;
                                          _promptedEnd = false;
                                          _roomVersion = snap.version;
                                          _focusedMultiplayerView = true;
                                          _focusedPlayerIndex = null;
                                          _peekingPlayerIndex = null;
                                          _pendingReconnectRoom = null;
                                          _reconnectBusy = false;
                                          _reconnectDismissed = false;
                                        });
                                        _applyRoomState(snap.state, force: true);
                                        _startRoomSync();
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        _showBanner('Sala criada: ${snap.code}');
                                        await _persistActiveRoom();
                                        await persistCreatorIdentity(creator);
                                      } catch (e) {
                                        if (!ctx.mounted) return;
                                        setModalState(() {
                                          busy = false;
                                          errorMsg = e is SyncException
                                              ? e.message
                                              : e.toString();
                                        });
                                      }
                                    },
                              child: const Text('Criar Sala'),
                            ),
                            FilledButton(
                              onPressed: busy ? null : () => joinRoom(),
                              child: const Text('Entrar'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _animateCoinFlip() async {
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: true,
      builder: (context) => _CoinFlipDialog(random: _random),
    );
    if (result != null && mounted) {
      final label = _roomCode != null
          ? '${_localActorName()} jogou Moeda: $result'
          : 'Moeda: $result';
      _showBanner(label);
      _emitTableEvent('coin', label);
    }
  }

  Future<void> _pickPlayerCount() async {
    final chosen = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Número de jogadores (máx. 6)'),
        children: [
          for (final count in [2, 3, 4, 5, 6])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, count),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('$count jogadores'),
                    if (count == _playerCount)
                      const Icon(Icons.check, color: AppTheme.accent, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _playerCount = chosen.clamp(2, 6);
        _resetGame();
      });
      _appendMatchLog('Mesa reiniciada ($_playerCount jogadores)');
      _scheduleRoomPush(fullReset: true);
    }
  }

  Future<void> _pickLayoutMode() async {
    final chosen = await showDialog<TableLayoutMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Layout da mesa'),
        children: [
          for (final mode in TableLayoutMode.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, mode),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Text(mode.label)),
                    if (mode == _layoutMode)
                      const Icon(Icons.check, color: AppTheme.accent, size: 18),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen != null && mounted) {
      setState(() {
        _layoutMode = chosen;
        _customRotations.clear();
      });
    }
  }

  Future<void> _renamePlayer(int index) async {
    final controller = TextEditingController(text: _players[index].name);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) => _ControllerScope(
        onDispose: controller.dispose,
        builder: (context) => AlertDialog(
          title: const Text('Alterar nome do jogador'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 24,
            decoration: const InputDecoration(labelText: 'Nome'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (saved != null && saved.isNotEmpty && mounted) {
      setState(() => _players[index].name = saved);
      _scheduleRoomPush(record: (p) => p.player(index).name = saved);
    }
  }

  Future<void> _openManaPool(int index) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final player = _players[index];
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Reserva de Mana — ${player.name}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            for (final key in player.manaPool.keys) {
                              player.manaPool[key] = 0;
                            }
                          });
                          update(() {});
                          _scheduleRoomPush(
                            record: (p) {
                              final patch = p.player(index);
                              patch.manaPoolDeltas.clear();
                              patch.manaPoolReplace = Map<String, int>.from(
                                player.manaPool,
                              );
                            },
                          );
                        },
                        child: const Text('Zerar'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final code in ['W', 'U', 'B', 'R', 'G', 'C'])
                        _ManaPoolTile(
                          code: code,
                          value: player.manaPool[code] ?? 0,
                          onDelta: (d) {
                            final next = (player.manaPool[code] ?? 0) + d;
                            if (next < 0) return;
                            setState(() => player.manaPool[code] = next);
                            update(() {});
                            _scheduleRoomPush(
                              record: (p) {
                                final patch = p.player(index);
                                if (patch.manaPoolReplace != null) {
                                  patch.manaPoolReplace![code] = next;
                                } else {
                                  patch.manaPoolDeltas[code] =
                                      (patch.manaPoolDeltas[code] ?? 0) + d;
                                }
                              },
                            );
                          },
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openNotesSheet() async {
    final ctrl = TextEditingController(text: _matchNotes);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _ControllerScope(
        onDispose: ctrl.dispose,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                4,
                20,
                MediaQuery.viewInsetsOf(ctx).bottom + 18,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.note_alt_outlined,
                        color: AppTheme.accent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Anotações rápidas da partida',
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                      if (ctrl.text.trim().isNotEmpty)
                        TextButton(
                          onPressed: () {
                            ctrl.clear();
                            setState(() => _matchNotes = '');
                            update(() {});
                          },
                          child: const Text('Limpar'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: ctrl,
                    autofocus: true,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      hintText:
                          'Cartas reveladas, ameaças, combos ou lembretes...',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) {
                      setState(() => _matchNotes = v);
                      update(() {});
                    },
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'As anotações são preenchidas automaticamente ao salvar no histórico.',
                    style: TextStyle(color: AppTheme.muted, fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Concluir'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<LocalCatalog?> _ensureLocalCatalog() async {
    if (_localCatalog != null) return _localCatalog;
    if (_catalogAttempted) return null;
    _catalogAttempted = true;
    final store = widget.store;
    if (store == null) return null;
    try {
      final catalog = LocalCatalog(store);
      await catalog.load();
      if (catalog.ready) {
        _localCatalog = catalog;
      }
    } catch (_) {}
    return _localCatalog;
  }

  Future<List<CommanderCandidate>> _searchCommanderCandidates(
    String rawQuery,
  ) async {
    final query = rawQuery.trim();
    if (query.isEmpty) return const [];
    final lower = query.toLowerCase();
    final results = <CommanderCandidate>[];
    final seenNames = <String>{};

    void addCandidate(CommanderCandidate candidate) {
      final key = candidate.name.trim().toLowerCase();
      if (key.isEmpty) return;
      if (seenNames.add(key)) {
        results.add(candidate);
      }
    }

    final store = widget.store;
    if (store != null) {
      try {
        final collection = await store.list();
        for (final card in collection) {
          if (card.name.toLowerCase().contains(lower)) {
            addCandidate(
              CommanderCandidate(
                name: card.name,
                imageUri: card.imageUri,
                artUri: deriveArtCropUri(
                  card.scryfallId,
                  cardJson: card.cardJson,
                  fallbackImageUri: card.imageUri,
                ),
                subtitle: 'Sua coleção (${card.setCode.toUpperCase()})',
              ),
            );
            if (results.length >= 6) break;
          }
        }
      } catch (_) {}
    }

    final api =
        widget.api ?? (store != null ? (_ownedApi ??= ScryfallClient(cache: store)) : null);
    if (api != null) {
      var gotApi = false;
      try {
        final searchRes = await api.searchPrints(query, maxPages: 1);
        for (final CardPrint card in searchRes.value) {
          addCandidate(
            CommanderCandidate(
              name: card.displayName,
              imageUri: card.imageUri,
              artUri:
                  extractArtCropFromJsonMap(card.raw) ??
                  deriveArtCropUri(card.id, fallbackImageUri: card.imageUri),
              subtitle: '${card.setName} (${card.setCode.toUpperCase()})',
            ),
          );
          gotApi = true;
          if (results.length >= 10) break;
        }
      } catch (_) {}

      if (!gotApi) {
        try {
          final fuzzyRes = await api.fuzzyName(query);
          final card = fuzzyRes.value;
          if (card != null) {
            addCandidate(
              CommanderCandidate(
                name: card.displayName,
                imageUri: card.imageUri,
                artUri:
                    extractArtCropFromJsonMap(card.raw) ??
                    deriveArtCropUri(card.id, fallbackImageUri: card.imageUri),
                subtitle: '${card.setName} (${card.setCode.toUpperCase()})',
              ),
            );
          }
        } catch (_) {}
      }
    }

    if (results.isEmpty) {
      final catalog = await _ensureLocalCatalog();
      if (catalog != null) {
        for (final card in catalog.cards.values) {
          if (card.name.toLowerCase().contains(lower) ||
              card.displayName.toLowerCase().contains(lower)) {
            addCandidate(
              CommanderCandidate(
                name: card.displayName,
                imageUri: card.imageUri,
                artUri:
                    extractArtCropFromJsonMap(card.raw) ??
                    deriveArtCropUri(card.id, fallbackImageUri: card.imageUri),
                subtitle: 'Catálogo local (${card.setCode.toUpperCase()})',
              ),
            );
            if (results.length >= 8) break;
          }
        }
      }
    }

    if (!seenNames.contains(lower)) {
      addCandidate(
        CommanderCandidate(
          name: query,
          subtitle: 'Usar apenas nome (sem imagem)',
        ),
      );
    }

    return results;
  }

  static final _scryfallUuidPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  String? _resolveDeckCommanderImageUri(DeckCard card) {
    final direct = card.imageUri?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final thumb = card.thumbnailUri?.trim();
    if (thumb != null && thumb.isNotEmpty) return thumb;
    final id = card.scryfallId.trim().toLowerCase();
    if (_scryfallUuidPattern.hasMatch(id)) {
      return 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';
    }
    return null;
  }

  String? _resolveDeckCommanderArtUri(DeckCard card) => deriveArtCropUri(
    card.scryfallId,
    cardJson: card.cardJson,
    fallbackImageUri: _resolveDeckCommanderImageUri(card),
  );

  Future<void> _openDeckOrCommanderPicker(int initialPlayerIndex) async {
    var targetIndex = initialPlayerIndex.clamp(0, _players.length - 1);
    final store = widget.store;
    if (store == null) {
      await _openCommanderPicker(targetIndex);
      return;
    }
    final decks = await store.decks();
    if (!mounted) return;
    if (decks.isEmpty) {
      await _openCommanderPicker(targetIndex);
      return;
    }
    final commandersByDeck = await store.deckCommanders();
    if (!mounted) return;

    Deck? pickedDeck;
    var openCommanderOnly = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          backgroundColor: AppTheme.surface,
          title: const Text('Deck / Cmdr'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < _players.length; i++)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(_players[i].name),
                            selected: targetIndex == i,
                            onSelected: (_) {
                              setModalState(() => targetIndex = i);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var idx = 0; idx < decks.length; idx++) ...[
                          if (idx > 0) const Divider(height: 1),
                          Builder(
                            builder: (_) {
                              final deck = decks[idx];
                              final commanders =
                                  commandersByDeck[deck.id] ??
                                  const <DeckCard>[];
                              final isSelected =
                                  _linkedDeckByPlayer[targetIndex] == deck.id;
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: Icon(
                                  Icons.shield_outlined,
                                  color: commanders.isNotEmpty || isSelected
                                      ? AppTheme.accent
                                      : AppTheme.muted,
                                ),
                                title: Text(
                                  deck.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      deck.format.label,
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: AppTheme.muted,
                                      ),
                                    ),
                                    if (commanders.isNotEmpty)
                                      Text(
                                        commanders.length >= 2
                                            ? 'Parceiros: ${commanders.map((c) => c.name).join(' & ')}'
                                            : 'Comandante: ${commanders.first.name}',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.accent,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      )
                                    else if (deck.format.hasCommander)
                                      const Text(
                                        'Sem comandante',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: AppTheme.muted,
                                        ),
                                      ),
                                  ],
                                ),
                                trailing: isSelected
                                    ? const Icon(
                                        Icons.check,
                                        color: AppTheme.accent,
                                        size: 18,
                                      )
                                    : null,
                                onTap: () {
                                  pickedDeck = deck;
                                  Navigator.pop(ctx);
                                },
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const Divider(height: 16),
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.search, color: AppTheme.accent),
                  title: const Text('Escolher só o comandante (sem deck)'),
                  subtitle: const Text(
                    'Buscar carta manualmente sem vincular deck',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  onTap: () {
                    openCommanderOnly = true;
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Fechar'),
            ),
          ],
        ),
      ),
    );

    if (!mounted) return;
    if (openCommanderOnly) {
      await _openCommanderPicker(targetIndex);
      return;
    }
    final selected = pickedDeck;
    if (selected == null) return;

    final commanders = commandersByDeck[selected.id] ?? const <DeckCard>[];
    final nextName = commanders.isEmpty
        ? null
        : commanders.map((c) => c.name).join(' & ');
    final nextImageUri = commanders
        .map(_resolveDeckCommanderImageUri)
        .whereType<String>()
        .firstOrNull;
    final nextArtUri = commanders
        .map(_resolveDeckCommanderArtUri)
        .whereType<String>()
        .firstOrNull;
    final hasPartner = commanders.length >= 2;
    final player = _players[targetIndex];

    setState(() {
      player.commanderName = nextName;
      player.commanderImageUri = nextImageUri;
      player.commanderArtUri = nextArtUri;
      if (hasPartner) {
        player.hasPartner = true;
      }
      if (selected.id != null) {
        _linkedDeckByPlayer[targetIndex] = selected.id!;
        _linkedDeckNameByPlayer[targetIndex] = selected.name;
      }
      player.deckName = selected.name;
      _explicitNoDeckPlayers.remove(targetIndex);
    });
    _scheduleRoomPush(
      record: (p) {
        final patch = p.player(targetIndex)
          ..commanderSet = true
          ..commanderName = nextName
          ..commanderImageUri = nextImageUri
          ..commanderArtUri = nextArtUri
          ..deckNameSet = true
          ..deckName = selected.name;
        if (hasPartner) {
          patch
            ..hasPartnerSet = true
            ..hasPartner = true;
        }
      },
    );
  }

  Future<void> _openCommanderPicker(int initialPlayerIndex) async {
    var targetIndex = initialPlayerIndex.clamp(0, _players.length - 1);
    final searchCtrl = TextEditingController(
      text: _players[targetIndex].commanderName ?? '',
    );
    var candidates = <CommanderCandidate>[];
    var searching = false;
    String? searchedQuery;

    await showDialog<void>(
      context: context,
      builder: (ctx) => _ControllerScope(
        onDispose: searchCtrl.dispose,
        builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          Future<void> runSearch() async {
            final q = searchCtrl.text.trim();
            if (q.isEmpty) return;
            setModalState(() {
              searching = true;
              searchedQuery = q;
            });
            final found = await _searchCommanderCandidates(q);
            if (!ctx.mounted) return;
            setModalState(() {
              candidates = found;
              searching = false;
            });
          }

          final currentPlayer = _players[targetIndex];
          return AlertDialog(
            backgroundColor: AppTheme.surface,
            title: const Text('Definir Comandante'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < _players.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(_players[i].name),
                                selected: targetIndex == i,
                                onSelected: (_) {
                                  setModalState(() {
                                    targetIndex = i;
                                    searchCtrl.text =
                                        _players[i].commanderName ?? '';
                                    candidates = [];
                                  });
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (currentPlayer.commanderName != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.background.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.accent.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.shield,
                              size: 16,
                              color: AppTheme.accent,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                currentPlayer.commanderName!,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  currentPlayer.commanderName = null;
                                  currentPlayer.commanderImageUri = null;
                                  currentPlayer.commanderArtUri = null;
                                  currentPlayer.deckName = null;
                                  _linkedDeckByPlayer.remove(targetIndex);
                                  _linkedDeckNameByPlayer.remove(targetIndex);
                                  _explicitNoDeckPlayers.add(targetIndex);
                                });
                                _scheduleRoomPush(
                                  record: (p) => p.player(targetIndex)
                                    ..commanderSet = true
                                    ..commanderName = null
                                    ..commanderImageUri = null
                                    ..commanderArtUri = null
                                    ..deckNameSet = true
                                    ..deckName = null,
                                );
                                setModalState(() {
                                  searchCtrl.clear();
                                });
                              },
                              child: const Text('Limpar'),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: searchCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Nome do comandante',
                              hintText: 'Ex: Atraxa, Praetors\' Voice',
                              isDense: true,
                            ),
                            onSubmitted: (_) => runSearch(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        FilledButton.tonal(
                          onPressed: searching ? null : runSearch,
                          child: const Text('Buscar'),
                        ),
                      ],
                    ),
                    if (searching)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (candidates.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      for (final candidate in candidates)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            candidate.imageUri != null
                                ? Icons.image_outlined
                                : Icons.shield_outlined,
                            color: AppTheme.accent,
                          ),
                          title: Text(candidate.name),
                          subtitle: candidate.subtitle.isEmpty
                              ? null
                              : Text(
                                  candidate.subtitle,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                          onTap: () {
                            setState(() {
                              currentPlayer.commanderName = candidate.name;
                              currentPlayer.commanderImageUri =
                                  candidate.imageUri;
                              currentPlayer.commanderArtUri = candidate.artUri;
                              currentPlayer.deckName = null;
                              _linkedDeckByPlayer.remove(targetIndex);
                              _linkedDeckNameByPlayer.remove(targetIndex);
                              _explicitNoDeckPlayers.add(targetIndex);
                            });
                            _scheduleRoomPush(
                              record: (p) => p.player(targetIndex)
                                ..commanderSet = true
                                ..commanderName = candidate.name
                                ..commanderImageUri = candidate.imageUri
                                ..commanderArtUri = candidate.artUri
                                ..deckNameSet = true
                                ..deckName = null,
                            );
                            Navigator.pop(ctx);
                          },
                        ),
                    ] else if (searchedQuery != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Nenhum resultado para "$searchedQuery".',
                        style: const TextStyle(
                          color: AppTheme.muted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Fechar'),
              ),
              if (searchCtrl.text.trim().isNotEmpty)
                FilledButton(
                  onPressed: () {
                    final typed = searchCtrl.text.trim();
                    if (typed.isEmpty) return;
                    final matched = candidates.where(
                      (c) => c.name.toLowerCase() == typed.toLowerCase(),
                    );
                    final pickedCandidate = matched.firstOrNull;
                    setState(() {
                      currentPlayer.commanderName = typed;
                      if (pickedCandidate != null) {
                        if (pickedCandidate.imageUri != null) {
                          currentPlayer.commanderImageUri =
                              pickedCandidate.imageUri;
                        }
                        if (pickedCandidate.artUri != null) {
                          currentPlayer.commanderArtUri =
                              pickedCandidate.artUri;
                        }
                      }
                      currentPlayer.deckName = null;
                      _linkedDeckByPlayer.remove(targetIndex);
                      _linkedDeckNameByPlayer.remove(targetIndex);
                      _explicitNoDeckPlayers.add(targetIndex);
                    });
                    _scheduleRoomPush(
                      record: (p) => p.player(targetIndex)
                        ..commanderSet = true
                        ..commanderName = currentPlayer.commanderName
                        ..commanderImageUri = currentPlayer.commanderImageUri
                        ..commanderArtUri = currentPlayer.commanderArtUri
                        ..deckNameSet = true
                        ..deckName = null,
                    );
                    Navigator.pop(ctx);
                  },
                child: const Text('Salvar nome'),
                ),
            ],
          );
        },
      ),
      ),
    );
  }

  Future<void> _openPlayerCounters(int index) async {
    final nameController = TextEditingController(text: _players[index].name);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _ControllerScope(
        onDispose: nameController.dispose,
        builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final player = _players[index];
          final linkedDeckName = _linkedDeckNameByPlayer[index] ?? player.deckName;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: nameController,
                      maxLength: 24,
                      decoration: const InputDecoration(
                        labelText: 'Nome do jogador',
                      ),
                      onChanged: (v) {
                        if (v.trim().isNotEmpty) {
                          final trimmed = v.trim();
                          setState(() => player.name = trimmed);
                          _scheduleRoomPush(
                            record: (p) => p.player(index).name = trimmed,
                          );
                        }
                      },
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.shield_outlined,
                        color: AppTheme.accent,
                      ),
                      title: Text(
                        player.commanderName ?? linkedDeckName ?? 'Deck / Cmdr',
                      ),
                      subtitle: Text(
                        player.commanderName != null
                            ? (linkedDeckName != null
                                  ? 'Deck: $linkedDeckName · Toque para alterar'
                                  : 'Deck / Cmdr · Toque para alterar')
                            : (linkedDeckName != null
                                  ? 'Deck / Cmdr · Sem comandante definido'
                                  : 'Escolha um deck ou busque o comandante'),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await _openDeckOrCommanderPicker(index);
                        if (context.mounted) update(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) => FittedBox(
                        fit: BoxFit.scaleDown,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            minWidth: constraints.maxWidth,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _CounterStepper(
                                label: 'Veneno',
                                value: player.poison,
                                dangerAt: 10,
                                onChanged: (v) {
                                  final delta = v - player.poison;
                                  setState(() => player.poison = v);
                                  if (delta != 0) {
                                    final sign =
                                        delta > 0 ? '+$delta' : '$delta';
                                    _appendMatchLog(
                                      '${player.name}: $sign Veneno (total $v)',
                                    );
                                  }
                                  update(() {});
                                  _checkAutoMatchEnd();
                                  _scheduleRoomPush(
                                    record: (p) =>
                                        p.player(index).poisonDelta += delta,
                                  );
                                },
                              ),
                              const SizedBox(width: 8),
                              _CounterStepper(
                                label: 'Taxa Cmdr',
                                value: player.commanderTax,
                                step: 2,
                                onChanged: (v) {
                                  final delta = v - player.commanderTax;
                                  setState(() => player.commanderTax = v);
                                  if (delta != 0) {
                                    final sign =
                                        delta > 0 ? '+$delta' : '$delta';
                                    _appendMatchLog(
                                      '${player.name}: $sign Taxa Cmdr (total $v)',
                                    );
                                  }
                                  update(() {});
                                  _scheduleRoomPush(
                                    record: (p) =>
                                        p.player(index).commanderTaxDelta +=
                                            delta,
                                  );
                                },
                              ),
                              const SizedBox(width: 8),
                              _CounterStepper(
                                label: 'Energia',
                                value: player.energy,
                                onChanged: (v) {
                                  final delta = v - player.energy;
                                  setState(() => player.energy = v);
                                  if (delta != 0) {
                                    final sign =
                                        delta > 0 ? '+$delta' : '$delta';
                                    _appendMatchLog(
                                      '${player.name}: $sign Energia (total $v)',
                                    );
                                  }
                                  update(() {});
                                  _scheduleRoomPush(
                                    record: (p) =>
                                        p.player(index).energyDelta += delta,
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Monarca'),
                      secondary: const Icon(
                        Icons.workspace_premium,
                        color: AppTheme.accent,
                      ),
                      value: _monarchIndex == index,
                      onChanged: (val) {
                        _setMonarch(val ? index : null);
                        update(() {});
                      },
                    ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Comandante com Parceiro (Partner)'),
                      subtitle: const Text(
                        'Habilita 2º marcador de dano de comandante',
                      ),
                      value: player.hasPartner,
                      onChanged: (val) {
                        setState(() => player.hasPartner = val);
                        update(() {});
                        _scheduleRoomPush(
                          record: (p) => p.player(index)
                            ..hasPartnerSet = true
                            ..hasPartner = val,
                        );
                      },
                    ),
                    const Divider(),
                    Text(
                      'Dano de Comandante recebido (21 = letal)',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 6),
                    for (var attacker = 0; attacker < _playerCount; attacker++)
                      _CommanderDamageRow(
                        label: attacker == index
                            ? '${_players[attacker].name} (Você mesmo)'
                            : _players[attacker].name,
                        isSelf: attacker == index,
                        showPartner: _players[attacker].hasPartner ||
                            (player.partnerDamage[attacker] ?? 0) > 0,
                        damage: player.commanderDamage[attacker] ?? 0,
                        partnerDamage: player.partnerDamage[attacker] ?? 0,
                        onDelta: (d) {
                          final current = player.commanderDamage[attacker] ?? 0;
                          if (current + d < 0) return;
                          final nextDmg = current + d;
                          setState(() {
                            player.commanderDamage[attacker] = nextDmg;
                            player.life -= d;
                          });
                          _recordCommanderDamageLog(
                            defenderIdx: index,
                            attackerIdx: attacker,
                            delta: d,
                            totalDamage: nextDmg,
                          );
                          update(() {});
                          _checkAutoMatchEnd();
                          _scheduleRoomPush(
                            record: (p) {
                              final patch = p.player(index);
                              patch.lifeDelta -= d;
                              patch.commanderDamageDeltas[attacker] =
                                  (patch.commanderDamageDeltas[attacker] ?? 0) +
                                  d;
                            },
                          );
                        },
                        onPartnerDelta: (d) {
                          final current = player.partnerDamage[attacker] ?? 0;
                          if (current + d < 0) return;
                          final nextDmg = current + d;
                          setState(() {
                            player.partnerDamage[attacker] = nextDmg;
                            player.life -= d;
                          });
                          _recordCommanderDamageLog(
                            defenderIdx: index,
                            attackerIdx: attacker,
                            delta: d,
                            totalDamage: nextDmg,
                            isPartner: true,
                          );
                          update(() {});
                          _checkAutoMatchEnd();
                          _scheduleRoomPush(
                            record: (p) {
                              final patch = p.player(index);
                              patch.lifeDelta -= d;
                              patch.partnerDamageDeltas[attacker] =
                                  (patch.partnerDamageDeltas[attacker] ?? 0) +
                                  d;
                            },
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
      ),
    );
  }

  void _showBanner(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
        ),
      );
  }

  int _quarterTurnsFor({
    required int playerIndex,
    required bool isTopRow,
    required int col,
    required int rowCount,
  }) {
    final override = _customRotations[playerIndex];
    if (override != null) return override % 4;
    return switch (_layoutMode) {
      TableLayoutMode.sameSide => 0,
      TableLayoutMode.allTop => 2,
      TableLayoutMode.allLeft => 3,
      TableLayoutMode.allRight => 1,
      TableLayoutMode.opposed => isTopRow ? 2 : 0,
      TableLayoutMode.aroundTable => rowCount == 1
          ? (isTopRow ? 2 : 0)
          : col == 0
          ? 1
          : col == rowCount - 1
          ? 3
          : (isTopRow ? 2 : 0),
    };
  }

  void _rotatePlayer(int index) {
    final topCount = _playerCount ~/ 2;
    final isTop = index < topCount;
    final col = isTop ? index : index - topCount;
    final rowCount = isTop ? topCount : _playerCount - topCount;
    final current = _quarterTurnsFor(
      playerIndex: index,
      isTopRow: isTop,
      col: col,
      rowCount: rowCount,
    );
    setState(() {
      _customRotations[index] = (current + 1) % 4;
    });
  }

  Alignment _rotateScreenVector(double sx, double sy, int turns) =>
      switch (turns % 4) {
        0 => Alignment(sx, sy),
        1 => Alignment(sy, -sx),
        2 => Alignment(-sx, -sy),
        _ => Alignment(-sy, sx),
      };

  Alignment? _fabLocalAlignmentFor({
    required bool isTop,
    required int col,
    required int rowCount,
    required int quarterTurns,
  }) {
    final sy = isTop ? 1.0 : -1.0;
    return _rotateScreenVector(0.0, sy, quarterTurns);
  }

  Alignment? _backButtonLocalAlignmentFor({
    required bool isTop,
    required int col,
    required int quarterTurns,
  }) {
    if (_roomCode != null || !isTop || col != 0) return null;
    return _rotateScreenVector(-1.0, -1.0, quarterTurns);
  }

  Future<bool> _releaseSeat(int seatIndex) async {
    if (seatIndex < 0 || seatIndex >= _players.length) return false;
    final store = widget.store;
    final serverUrl = _roomServerUrl;
    final roomCode = _roomCode;
    if (roomCode == null || serverUrl == null || store == null) {
      setState(() {
        _players[seatIndex].claimedBy = null;
        _players[seatIndex].name = 'Jogador ${seatIndex + 1}';
      });
      return true;
    }

    final client = _makeSyncClient(store);
    final session = await client.loadSession().catchError((_) => null);
    try {
      MatchRoomSnapshot snap;
      try {
        snap = await client.patchMatchRoom(
          serverUrl,
          roomCode,
          {'release_seat': seatIndex},
          session: session,
          roomToken: _roomToken,
        );
      } on SyncException catch (e) {
        if (e.statusCode == 400) {
          snap = await client.patchMatchRoom(
            serverUrl,
            roomCode,
            {
              'player_index': seatIndex,
              'player_patch': {
                'claimed_by': null,
                'name': 'Jogador ${seatIndex + 1}',
              },
            },
            session: session,
            roomToken: _roomToken,
          );
        } else if (e.statusCode == 404 ||
            e.statusCode == 405 ||
            e.statusCode == 501) {
          _roomSupportsPatch = false;
          setState(() {
            _players[seatIndex].claimedBy = null;
            _players[seatIndex].name = 'Jogador ${seatIndex + 1}';
          });
          snap = await client.updateMatchRoom(
            serverUrl,
            roomCode,
            _exportRoomState(),
            session: session,
            roomToken: _roomToken,
          );
        } else {
          rethrow;
        }
      }
      if (!mounted) return false;
      setState(() {
        if (snap.version > _roomVersion) {
          _roomVersion = snap.version;
        }
      });
      _applyRoomState(snap.state, force: true);
      _showBanner('Vaga ${seatIndex + 1} liberada!');
      return true;
    } on SyncException catch (e) {
      if (mounted) _showBanner(e.message);
      return false;
    } catch (e) {
      if (mounted) _showBanner('Não foi possível liberar a vaga: $e');
      return false;
    }
  }

  Future<void> _pickMySeat() async {
    final store = widget.store;
    final client = store == null ? null : _makeSyncClient(store);
    final session = client == null
        ? null
        : await client.loadSession().catchError((_) => null);
    final myClientId = (store != null && _roomCode != null)
        ? await _resolveClientId(store, session)
        : _myClientId;
    if (!mounted) return;

    int? releasingSeat;
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => SimpleDialog(
          title: const Text('Qual jogador é você neste celular?'),
          children: [
            for (var i = 0; i < _players.length; i++)
              Builder(
                builder: (_) {
                  final p = _players[i];
                  final owner = p.claimedBy?.trim() ?? '';
                  final isClaimed = owner.isNotEmpty;
                  final isMine = i == _mySeatIndex ||
                      (isClaimed && myClientId != null && owner == myClientId);
                  final isTakenByOther =
                      _roomCode != null && isClaimed && !isMine;
                  final canRelease =
                      _roomCode != null && _isRoomHost && isTakenByOther;
                  final statusLabel = !isClaimed
                      ? (isMine ? 'Sua vaga' : 'Livre')
                      : isMine
                      ? 'Ocupado por ${p.name} (Você)'
                      : 'Ocupado por ${p.name}';
                  return SimpleDialogOption(
                    onPressed: isTakenByOther
                        ? null
                        : () => Navigator.pop(ctx, i),
                    child: Opacity(
                      opacity: (isTakenByOther && !canRelease) ? 0.55 : 1.0,
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  p.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  statusLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: !isClaimed && !isMine
                                        ? Colors.greenAccent
                                        : isMine
                                        ? AppTheme.accent
                                        : AppTheme.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (isMine) ...[
                            if (isClaimed)
                              Container(
                                margin: const EdgeInsets.only(right: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: AppTheme.accent.withValues(
                                      alpha: 0.5,
                                    ),
                                  ),
                                ),
                                child: const Text(
                                  'Sua vaga',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.accent,
                                  ),
                                ),
                              ),
                            const Icon(
                              Icons.check,
                              color: AppTheme.accent,
                              size: 18,
                            ),
                          ] else if (canRelease)
                            TextButton(
                              onPressed: releasingSeat != null
                                  ? null
                                  : () async {
                                      setDialogState(() => releasingSeat = i);
                                      await _releaseSeat(i);
                                      if (ctx.mounted) {
                                        setDialogState(
                                          () => releasingSeat = null,
                                        );
                                      }
                                    },
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                              ),
                              child: releasingSeat == i
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Text('Liberar vaga'),
                            )
                          else if (isTakenByOther)
                            const Icon(
                              Icons.lock_outline,
                              color: AppTheme.muted,
                              size: 16,
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    if (_roomCode == null ||
        _roomServerUrl == null ||
        store == null ||
        client == null ||
        !_roomSupportsPatch) {
      setState(() {
        _mySeatIndex = chosen;
        _focusedPlayerIndex = null;
      });
      await _persistActiveRoom();
      return;
    }

    final clientId = myClientId ?? await _resolveClientId(store, session);
    final currentSeatName =
        (_mySeatIndex >= 0 && _mySeatIndex < _players.length)
        ? _players[_mySeatIndex].name.trim()
        : '';
    final isGenericCurrent =
        currentSeatName == 'Jogador ${_mySeatIndex + 1}' ||
        currentSeatName.isEmpty;
    final cachedGuest =
        session == null ? await _loadCachedGuestName(store) : null;
    final rawDisplayName = !isGenericCurrent
        ? currentSeatName
        : (session?.username.trim().isNotEmpty == true
              ? session!.username.trim()
              : (cachedGuest ?? ''));
    final displayName = rawDisplayName.length > 24
        ? rawDisplayName.substring(0, 24)
        : rawDisplayName;

    try {
      final snap = await client.patchMatchRoom(
        _roomServerUrl!,
        _roomCode!,
        {
          'claim_seat': {
            'client_id': clientId,
            if (displayName.isNotEmpty) 'name': displayName,
            'preferred_index': chosen,
          },
        },
        session: session,
        roomToken: _roomToken,
      );
      if (!mounted) return;
      final assigned = _findSeatIndexByClientId(snap.state, clientId) ?? chosen;
      setState(() {
        _myClientId = clientId;
        _mySeatIndex = assigned;
        _focusedPlayerIndex = null;
        if (snap.version > _roomVersion) {
          _roomVersion = snap.version;
        }
      });
      _applyRoomState(snap.state, force: true);
      await _persistActiveRoom();
    } on SyncException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 404 || e.statusCode == 405 || e.statusCode == 501) {
        setState(() {
          _roomSupportsPatch = false;
          _mySeatIndex = chosen;
          _focusedPlayerIndex = null;
        });
        await _persistActiveRoom();
      } else {
        _showBanner(e.message);
      }
    }
  }

  Future<void> _openQuickCommanderDamageSheet({
    int? initialDefenderIndex,
    int? initialAttackerIndex,
  }) async {
    if (_players.isEmpty) return;
    final myIdx = _mySeatIndex.clamp(0, _players.length - 1);
    var defenderIdx =
        (initialDefenderIndex ?? myIdx).clamp(0, _players.length - 1);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final defender = _players[defenderIdx];
          final attackers = <int>[
            if (initialAttackerIndex != null &&
                initialAttackerIndex >= 0 &&
                initialAttackerIndex < _players.length &&
                initialAttackerIndex != defenderIdx)
              initialAttackerIndex,
            for (var i = 0; i < _players.length; i++)
              if (i != defenderIdx && i != initialAttackerIndex) i,
            defenderIdx,
          ];

          void applyDelta(
            int attackerIdx,
            int rawDelta, {
            bool isPartner = false,
          }) {
            final current = isPartner
                ? (defender.partnerDamage[attackerIdx] ?? 0)
                : (defender.commanderDamage[attackerIdx] ?? 0);
            final delta = rawDelta < 0
                ? (current == 0 ? 0 : -min(-rawDelta, current))
                : rawDelta;
            if (delta == 0) return;
            final nextDmg = current + delta;
            setState(() {
              if (isPartner) {
                defender.partnerDamage[attackerIdx] = nextDmg;
              } else {
                defender.commanderDamage[attackerIdx] = nextDmg;
              }
              defender.life -= delta;
            });
            _recordCommanderDamageLog(
              defenderIdx: defenderIdx,
              attackerIdx: attackerIdx,
              delta: delta,
              totalDamage: nextDmg,
              isPartner: isPartner,
            );
            update(() {});
            _checkAutoMatchEnd();
            _scheduleRoomPush(
              record: (p) {
                final patch = p.player(defenderIdx);
                patch.lifeDelta -= delta;
                if (isPartner) {
                  patch.partnerDamageDeltas[attackerIdx] =
                      (patch.partnerDamageDeltas[attackerIdx] ?? 0) + delta;
                } else {
                  patch.commanderDamageDeltas[attackerIdx] =
                      (patch.commanderDamageDeltas[attackerIdx] ?? 0) + delta;
                }
              },
            );
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.security_outlined,
                        size: 20,
                        color: AppTheme.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Dano de Comandante em ${defender.name}',
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                      ),
                      Text(
                        '${defender.life} vida',
                        style: const TextStyle(
                          color: AppTheme.accent,
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Recebido de cada oponente (21 = letal · ajusta a vida automaticamente)',
                    style: TextStyle(color: AppTheme.muted, fontSize: 11.5),
                  ),
                  if (_players.length > 1) ...[
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < _players.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  i == myIdx
                                      ? '${_players[i].name} (Você)'
                                      : _players[i].name,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                selected: defenderIdx == i,
                                onSelected: (_) =>
                                    update(() => defenderIdx = i),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  for (final attacker in attackers) ...[
                    Builder(
                      builder: (_) {
                        final src = _players[attacker];
                        final dmg = defender.commanderDamage[attacker] ?? 0;
                        final partnerDmg =
                            defender.partnerDamage[attacker] ?? 0;
                        final showPartner = src.hasPartner || partnerDmg > 0;
                        final highlighted = initialAttackerIndex == attacker;
                        final isSelf = attacker == defenderIdx;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: highlighted
                                ? AppTheme.accent.withValues(alpha: 0.14)
                                : AppTheme.background.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: highlighted
                                  ? AppTheme.accent
                                  : Colors.white12,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          isSelf
                                              ? '${src.name} (Você mesmo)'
                                              : src.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13,
                                            color: highlighted
                                                ? AppTheme.accent
                                                : AppTheme.foreground,
                                          ),
                                        ),
                                        if (src.commanderName != null &&
                                            src.commanderName!
                                                .trim()
                                                .isNotEmpty)
                                          Text(
                                            src.commanderName!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.muted,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  _QuickCmdrStepper(
                                    value: dmg,
                                    onDelta: (d) => applyDelta(attacker, d),
                                  ),
                                ],
                              ),
                              if (showPartner) ...[
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Parceiro',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: AppTheme.muted,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _QuickCmdrStepper(
                                      value: partnerDmg,
                                      onDelta: (d) => applyDelta(
                                        attacker,
                                        d,
                                        isPartner: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 4),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Fechar'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  CompanionPlayerViewData _toViewData(int index) {
    final p = _players[index];
    final myIdx = _mySeatIndex.clamp(0, _players.length - 1);
    final selfPlayer = _players[myIdx];
    final maxCmdr = [
      ...p.commanderDamage.values,
      ...p.partnerDamage.values,
    ].fold<int>(0, (a, b) => a > b ? a : b);
    final damageDealtToSelf = index == myIdx
        ? 0
        : (selfPlayer.commanderDamage[index] ?? 0) +
              (selfPlayer.partnerDamage[index] ?? 0);
    return CompanionPlayerViewData(
      index: index,
      name: p.name,
      life: p.life,
      color: p.color,
      isMonarch: _monarchIndex == index,
      poison: p.poison,
      commanderTax: p.commanderTax,
      energy: p.energy,
      maxCommanderDamage: maxCmdr,
      damageDealtToSelf: damageDealtToSelf,
      isClaimed: p.claimedBy?.trim().isNotEmpty ?? false,
      commanderName: p.commanderName,
      commanderImageUri: p.commanderImageUri,
      commanderArtUri: p.commanderArtUri,
    );
  }

  List<TriggerFlag> _activeTriggerFlagsFor(int index) {
    if (_roomCode == null || index != _mySeatIndex) {
      return const <TriggerFlag>[];
    }
    return _triggerFlags.where((f) => f.active).toList(growable: false);
  }

  void _setMonarch(int? nextMonarch) {
    final prevMonarch = _monarchIndex;
    setState(() => _monarchIndex = nextMonarch);
    if (nextMonarch != prevMonarch) {
      if (nextMonarch != null &&
          nextMonarch >= 0 &&
          nextMonarch < _players.length) {
        _appendMatchLog('${_players[nextMonarch].name} assumiu o Monarca');
      } else if (nextMonarch == null &&
          prevMonarch != null &&
          prevMonarch >= 0 &&
          prevMonarch < _players.length) {
        _appendMatchLog('${_players[prevMonarch].name} perdeu o Monarca');
      }
    }
    _scheduleRoomPush(
      record: (p) {
        p.monarchChanged = true;
        p.monarchIndex = nextMonarch;
      },
    );
  }

  void _claimMonarch(int index) => _setMonarch(index);

  Widget _buildSpotlightQuadrant(int index) => RepaintBoundary(
    child: DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (_) => _claimMonarch(index),
      builder: (context, candidateData, rejectedData) => _PlayerQuadrant(
        playerIndex: index,
        state: _players[index],
        playerNames: [for (final p in _players) p.name],
        isMonarch: _monarchIndex == index,
        crownHover: candidateData.isNotEmpty,
        isStarting: _startingPlayer == index,
        isRoulette: _rouletteIndex == index,
        activeTriggerFlags: _activeTriggerFlagsFor(index),
        onDelta: (d) => _changeLife(index, d),
        onRename: () => _renamePlayer(index),
        onOpenMana: () => _openManaPool(index),
        onClaimMonarch: () =>
            _setMonarch(_monarchIndex == index ? null : index),
        onOpenCounters: () => _openPlayerCounters(index),
        pinnedAchievement: _effectivePinnedAchievement,
        onTriggerPakal:
            (_effectivePinnedAchievement != null &&
                _roomCode != null &&
                index == _mySeatIndex)
            ? _triggerPakalSound
            : null,
        onPickAchievement:
            (_unlockedAchievementIds.isNotEmpty &&
                _roomCode != null &&
                index == _mySeatIndex)
            ? _openPinnedAchievementPicker
            : null,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final topCount = _playerCount ~/ 2;
    final bottomCount = _playerCount - topCount;
    final playerNames = [for (final p in _players) p.name];

    Widget buildPlayer(
      int idx, {
      required bool isTop,
      required int col,
      required int rowCount,
    }) {
      final turns = _quarterTurnsFor(
        playerIndex: idx,
        isTopRow: isTop,
        col: col,
        rowCount: rowCount,
      );
      final fabAlignment = _fabLocalAlignmentFor(
        isTop: isTop,
        col: col,
        rowCount: rowCount,
        quarterTurns: turns,
      );
      final backAlignment = _backButtonLocalAlignmentFor(
        isTop: isTop,
        col: col,
        quarterTurns: turns,
      );
      return Expanded(
        child: RepaintBoundary(
          child: RotatedBox(
            quarterTurns: turns,
            child: DragTarget<int>(
              onWillAcceptWithDetails: (details) => details.data != idx,
              onAcceptWithDetails: (_) => _claimMonarch(idx),
              builder: (context, candidateData, rejectedData) => _PlayerQuadrant(
                playerIndex: idx,
                state: _players[idx],
                playerNames: playerNames,
                isMonarch: _monarchIndex == idx,
                crownHover: candidateData.isNotEmpty,
                isStarting: _startingPlayer == idx,
                isRoulette: _rouletteIndex == idx,
                activeTriggerFlags: _activeTriggerFlagsFor(idx),
                fabAlignment: fabAlignment,
                backButtonAlignment: backAlignment,
                onDelta: (d) => _changeLife(idx, d),
                onRename: () => _renamePlayer(idx),
                onOpenMana: () => _openManaPool(idx),
                onClaimMonarch: () =>
                    _setMonarch(_monarchIndex == idx ? null : idx),
                onOpenCounters: () => _openPlayerCounters(idx),
                onRotate: () => _rotatePlayer(idx),
                pinnedAchievement: _effectivePinnedAchievement,
                onTriggerPakal:
                    (_effectivePinnedAchievement != null &&
                        _roomCode != null &&
                        idx == _mySeatIndex)
                    ? _triggerPakalSound
                    : null,
                onPickAchievement:
                    (_unlockedAchievementIds.isNotEmpty &&
                        _roomCode != null &&
                        idx == _mySeatIndex)
                    ? _openPinnedAchievementPicker
                    : null,
              ),
            ),
          ),
        ),
      );
    }

    final myIdx = _mySeatIndex.clamp(0, _players.length - 1);
    final focusedIdx = (_focusedPlayerIndex ?? myIdx).clamp(
      0,
      _players.length - 1,
    );
    final showFocused = _roomCode != null && _focusedMultiplayerView;
    final showReconnectBanner =
        _roomCode == null &&
        _pendingReconnectRoom != null &&
        !_reconnectDismissed;
    final totalReceivedCmdrDamage = [
      ..._players[myIdx].commanderDamage.values,
      ..._players[myIdx].partnerDamage.values,
    ].fold<int>(0, (a, b) => a + b);
    final peekingIdx = _peekingPlayerIndex;
    final peekingData = (showFocused &&
            peekingIdx != null &&
            peekingIdx >= 0 &&
            peekingIdx < _players.length)
        ? _toViewData(peekingIdx)
        : null;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                if (showReconnectBanner)
                  Container(
                    padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
                    color: AppTheme.surface,
                    child: Row(
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Voltar',
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.arrow_back, size: 20),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: ActionChip(
                            key: const ValueKey('reconnect_room_chip'),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: AppTheme.accent.withValues(
                              alpha: 0.16,
                            ),
                            side: BorderSide(
                              color: AppTheme.accent.withValues(alpha: 0.65),
                            ),
                            avatar: _reconnectBusy
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppTheme.accent,
                                    ),
                                  )
                                : const Icon(
                                    Icons.sync_rounded,
                                    size: 16,
                                    color: AppTheme.accent,
                                  ),
                            label: Text(
                              'Reconectar à sala ${_pendingReconnectRoom!.roomCode}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.accent,
                                fontWeight: FontWeight.w800,
                                fontSize: 12.5,
                              ),
                            ),
                            onPressed: _reconnectBusy
                                ? null
                                : () => unawaited(
                                    _reconnectFromCache(_pendingReconnectRoom!),
                                  ),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Dispensar reconexão',
                          onPressed: _reconnectBusy
                              ? null
                              : () => setState(() => _reconnectDismissed = true),
                          icon: const Icon(
                            Icons.close,
                            size: 18,
                            color: AppTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_roomCode != null)
                  Container(
                    padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
                    color: AppTheme.surface,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Voltar',
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.arrow_back, size: 20),
                            ),
                            Tooltip(
                              message: _roomLastSyncFailed
                                  ? 'Sem conexão — alterações na fila para reenvio'
                                  : (_sseConnected
                                        ? 'Tempo real ativo (SSE)'
                                        : 'Modo polling — reconectando tempo real'),
                              child: Icon(
                                Icons.circle,
                                key: const ValueKey(
                                  'room_connection_status_dot',
                                ),
                                color: _roomLastSyncFailed
                                    ? Colors.redAccent
                                    : (_sseConnected
                                          ? Colors.greenAccent
                                          : Colors.amberAccent),
                                size: 9,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: InkWell(
                                onTap: _openMultiplayerRoomDialog,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'AO VIVO • $_roomCode',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (_roomLastSyncFailed || !_sseConnected)
                                      Text(
                                        _roomLastSyncFailed
                                            ? 'Reenviando…'
                                            : 'Polling',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          height: 1.1,
                                          fontWeight: FontWeight.w700,
                                          color: _roomLastSyncFailed
                                              ? Colors.redAccent
                                              : Colors.amberAccent,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: _pickMySeat,
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppTheme.background.withValues(
                                    alpha: 0.6,
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.person_outline,
                                      size: 14,
                                      color: AppTheme.accent,
                                    ),
                                    const SizedBox(width: 4),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxWidth: 76,
                                      ),
                                      child: Text(
                                        _players[myIdx].name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            FilledButton.tonalIcon(
                              key: const ValueKey('companion_view_toggle'),
                              onPressed: _toggleMultiplayerView,
                              style: FilledButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                minimumSize: const Size(0, 38),
                                tapTargetSize: MaterialTapTargetSize.padded,
                              ),
                              icon: Icon(
                                _focusedMultiplayerView
                                    ? Icons.grid_view_rounded
                                    : Icons.smartphone,
                                size: 16,
                              ),
                              label: Text(
                                _focusedMultiplayerView
                                    ? 'Mesa Geral'
                                    : 'Companion',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_focusedMultiplayerView)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 2, 0, 2),
                            child: LayoutBuilder(
                              builder: (context, constraints) => FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minWidth: constraints.maxWidth,
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          _TopBarQuickButton(
                                            icon: Icons.note_alt_outlined,
                                            label: 'Notas',
                                            highlighted:
                                                _matchNotes.trim().isNotEmpty,
                                            onTap: _openNotesSheet,
                                          ),
                                          const SizedBox(width: 8),
                                          _TopBarQuickButton(
                                            icon: Icons.shield_outlined,
                                            label: 'Deck / Cmdr',
                                            highlighted:
                                                _players[focusedIdx]
                                                    .commanderName !=
                                                null ||
                                                _linkedDeckByPlayer[focusedIdx] !=
                                                    null,
                                            onTap: () =>
                                                _openDeckOrCommanderPicker(
                                                  focusedIdx,
                                                ),
                                          ),
                                          const SizedBox(width: 8),
                                          _TopBarQuickButton(
                                            icon: Icons.security_outlined,
                                            label: 'Dano Cmdr',
                                            highlighted:
                                                totalReceivedCmdrDamage > 0,
                                            onTap: () => unawaited(
                                              _openQuickCommanderDamageSheet(
                                                initialAttackerIndex:
                                                    focusedIdx != myIdx
                                                    ? focusedIdx
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 8),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            key: const Key(
                                              'life-counter-match-log-button',
                                            ),
                                            tooltip: 'Log da Mesa',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: _openMatchLogSheet,
                                            icon: const Icon(
                                              Icons.history_rounded,
                                              size: 20,
                                              color: AppTheme.accent,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Ferramentas da mesa',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: _openDiceAndTools,
                                            icon: const Icon(
                                              Icons.casino,
                                              size: 20,
                                              color: AppTheme.accent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (showFocused)
                  Expanded(
                    child: CompanionView(
                      players: [
                        for (var i = 0; i < _players.length; i++) _toViewData(i),
                      ],
                      mySeatIndex: myIdx,
                      focusedPlayerIndex: focusedIdx,
                      hotkeys: _hotkeys,
                      triggerFlags: _triggerFlags,
                      spotlightChild: _buildSpotlightQuadrant(focusedIdx),
                      onFocusPlayer: (idx) => setState(() {
                        _focusedPlayerIndex = idx == myIdx ? null : idx;
                      }),
                      onResetFocusToSelf: () => setState(() {
                        _focusedPlayerIndex = null;
                      }),
                      onPeekCommanderStart: (idx) => setState(() {
                        _peekingPlayerIndex = idx;
                      }),
                      onPeekCommanderEnd: () {
                        if (_peekingPlayerIndex != null) {
                          setState(() => _peekingPlayerIndex = null);
                        }
                      },
                      onClaimMonarch: _claimMonarch,
                      onToggleTriggerFlag: _toggleTriggerFlag,
                      onAddTriggerFlag: _addCustomTriggerFlag,
                      onRemoveTriggerFlag: _removeTriggerFlag,
                      onTriggerHotkey: _applyHotkey,
                      onEditHotkey: _editHotkey,
                      onOpenCommanderDamage: (attackerIdx) => unawaited(
                        _openQuickCommanderDamageSheet(
                          initialAttackerIndex: attackerIdx,
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Stack(
                      children: [
                        Column(
                          children: [
                            if (topCount > 0)
                              Expanded(
                                child: Row(
                                  children: [
                                    for (var i = 0; i < topCount; i++)
                                      buildPlayer(
                                        i,
                                        isTop: true,
                                        col: i,
                                        rowCount: topCount,
                                      ),
                                  ],
                                ),
                              ),
                            Expanded(
                              child: Row(
                                children: [
                                  for (var i = 0; i < bottomCount; i++)
                                    buildPlayer(
                                      topCount + i,
                                      isTop: false,
                                      col: i,
                                      rowCount: bottomCount,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Center(
                          child: _CenterTableBar(
                            isRoomConnected: _roomCode != null,
                            isRollingFirst: _rollingFirst,
                            hasCommanderOrDeck:
                                _players[myIdx].commanderName != null ||
                                _linkedDeckByPlayer[myIdx] != null,
                            onOpenTools: _openDiceAndTools,
                            onOpenMatchLog: _openMatchLogSheet,
                            onFirstPlayer: _animateFirstPlayer,
                            onPickDeckOrCommander: () =>
                                _openDeckOrCommanderPicker(myIdx),
                            onReset: _confirmResetGame,
                            onOpenRoom: widget.store == null
                                ? null
                                : _openMultiplayerRoomDialog,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            if (_roomCode == null && !showReconnectBanner)
              Positioned(
                top: 8,
                left: 8,
                child: IconButton.filledTonal(
                  tooltip: 'Voltar',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
            if (peekingData != null) CommanderPeekOverlay(player: peekingData),
          ],
        ),
      ),
    );
  }
}

class _CenterTableBar extends StatelessWidget {
  const _CenterTableBar({
    required this.isRoomConnected,
    required this.isRollingFirst,
    required this.hasCommanderOrDeck,
    required this.onOpenTools,
    required this.onOpenMatchLog,
    required this.onFirstPlayer,
    required this.onPickDeckOrCommander,
    required this.onReset,
    this.onOpenRoom,
  });

  final bool isRoomConnected;
  final bool isRollingFirst;
  final bool hasCommanderOrDeck;
  final VoidCallback onOpenTools;
  final VoidCallback onOpenMatchLog;
  final VoidCallback onFirstPlayer;
  final VoidCallback onPickDeckOrCommander;
  final VoidCallback onReset;
  final VoidCallback? onOpenRoom;

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: (screenWidth - 24).clamp(200.0, 360.0)),
      child: Material(
        color: AppTheme.background.withValues(alpha: 0.94),
        elevation: 8,
        shadowColor: Colors.black,
        shape: StadiumBorder(
          side: BorderSide(
            color: isRoomConnected
                ? Colors.greenAccent.withValues(alpha: 0.55)
                : AppTheme.accent.withValues(alpha: 0.45),
            width: 1.2,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CenterBarButton(
                  icon: Icons.casino,
                  tooltip: 'Ferramentas da mesa',
                  color: AppTheme.accent,
                  onPressed: onOpenTools,
                ),
                _CenterBarButton(
                  key: const Key('life-counter-match-log-button'),
                  icon: Icons.history_rounded,
                  tooltip: 'Log da Mesa',
                  color: AppTheme.foreground,
                  onPressed: onOpenMatchLog,
                ),
                _CenterBarButton(
                  icon: Icons.explore_outlined,
                  tooltip: 'Sortear 1º jogador',
                  color: isRollingFirst ? AppTheme.accent : AppTheme.foreground,
                  onPressed: onFirstPlayer,
                ),
                _CenterBarButton(
                  icon: Icons.style_outlined,
                  tooltip: 'Deck / Cmdr',
                  color: hasCommanderOrDeck
                      ? AppTheme.accent
                      : AppTheme.foreground,
                  onPressed: onPickDeckOrCommander,
                ),
                _CenterBarButton(
                  icon: Icons.restart_alt,
                  tooltip: 'Reiniciar mesa',
                  color: AppTheme.foreground,
                  onPressed: onReset,
                ),
                _CenterBarButton(
                  icon: Icons.wifi_tethering,
                  tooltip: 'Sala Ao Vivo',
                  color: isRoomConnected
                      ? Colors.greenAccent
                      : AppTheme.foreground,
                  highlightedBg: isRoomConnected
                      ? Colors.greenAccent.withValues(alpha: 0.16)
                      : null,
                  onPressed: onOpenRoom,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CenterBarButton extends StatelessWidget {
  const _CenterBarButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
    this.highlightedBg,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;
  final Color? highlightedBg;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: highlightedBg == null
          ? null
          : BoxDecoration(
              color: highlightedBg,
              shape: BoxShape.circle,
            ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        padding: const EdgeInsets.all(8),
        icon: Icon(icon, size: 21, color: color),
      ),
    );
  }
}

class _QuickCmdrStepper extends StatelessWidget {
  const _QuickCmdrStepper({
    required this.value,
    required this.onDelta,
  });

  final int value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    Widget stepBtn(String text, VoidCallback? onTap, {bool positive = false}) =>
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minWidth: 32, minHeight: 30),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: onTap == null
                  ? Colors.white.withValues(alpha: 0.04)
                  : positive
                  ? AppTheme.accent.withValues(alpha: 0.18)
                  : Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: onTap == null
                    ? Colors.white10
                    : positive
                    ? AppTheme.accent.withValues(alpha: 0.55)
                    : Colors.white24,
              ),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: onTap == null
                    ? AppTheme.muted.withValues(alpha: 0.45)
                    : positive
                    ? AppTheme.accent
                    : AppTheme.foreground,
              ),
            ),
          ),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        stepBtn('-5', value <= 0 ? null : () => onDelta(-5)),
        const SizedBox(width: 4),
        stepBtn('-1', value <= 0 ? null : () => onDelta(-1)),
        SizedBox(
          width: 30,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 15,
              color: value >= 21 ? Colors.redAccent : AppTheme.foreground,
            ),
          ),
        ),
        stepBtn('+1', () => onDelta(1), positive: true),
        const SizedBox(width: 4),
        stepBtn('+5', () => onDelta(5), positive: true),
      ],
    );
  }
}

class _TopBarQuickButton extends StatelessWidget {
  const _TopBarQuickButton({
    required this.icon,
    required this.label,
    required this.highlighted,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: highlighted
              ? AppTheme.accent.withValues(alpha: 0.18)
              : AppTheme.background.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: highlighted
                ? AppTheme.accent.withValues(alpha: 0.65)
                : Colors.white12,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: highlighted ? AppTheme.accent : AppTheme.muted,
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: highlighted ? AppTheme.accent : AppTheme.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlayerState {
  _PlayerState({
    required this.name,
    required this.life,
    required this.color,
    required this.commanderDamage,
    required this.partnerDamage,
  });

  String name;
  String? claimedBy;
  int life;
  int recentDelta = 0;
  Timer? deltaTimer;
  int poison = 0;
  int commanderTax = 0;
  int energy = 0;
  bool hasPartner = false;
  String? commanderName;
  String? commanderImageUri;
  String? commanderArtUri;
  String? deckName;
  final Color color;
  final Map<int, int> commanderDamage;
  final Map<int, int> partnerDamage;
  final Map<String, int> manaPool = {
    'W': 0,
    'U': 0,
    'B': 0,
    'R': 0,
    'G': 0,
    'C': 0,
  };
}

class _PlayerQuadrant extends StatefulWidget {
  const _PlayerQuadrant({
    required this.playerIndex,
    required this.state,
    required this.playerNames,
    required this.isMonarch,
    required this.crownHover,
    required this.isStarting,
    required this.isRoulette,
    required this.onDelta,
    required this.onRename,
    required this.onOpenMana,
    required this.onClaimMonarch,
    required this.onOpenCounters,
    this.activeTriggerFlags = const [],
    this.fabAlignment,
    this.backButtonAlignment,
    this.onRotate,
    this.pinnedAchievement,
    this.onTriggerPakal,
    this.onPickAchievement,
  });

  final int playerIndex;
  final _PlayerState state;
  final List<String> playerNames;
  final bool isMonarch;
  final bool crownHover;
  final bool isStarting;
  final bool isRoulette;
  final ValueChanged<int> onDelta;
  final VoidCallback onRename;
  final VoidCallback onOpenMana;
  final VoidCallback onClaimMonarch;
  final VoidCallback onOpenCounters;
  final List<TriggerFlag> activeTriggerFlags;
  final Alignment? fabAlignment;
  final Alignment? backButtonAlignment;
  final VoidCallback? onRotate;
  final AchievementDefinition? pinnedAchievement;
  final VoidCallback? onTriggerPakal;
  final VoidCallback? onPickAchievement;

  @override
  State<_PlayerQuadrant> createState() => _PlayerQuadrantState();
}

class _PlayerQuadrantState extends State<_PlayerQuadrant> {
  Timer? _repeatTimer;

  @override
  void dispose() {
    _repeatTimer?.cancel();
    super.dispose();
  }

  void _startHold(int step) {
    _repeatTimer?.cancel();
    widget.onDelta(step);
    _repeatTimer = Timer.periodic(
      const Duration(milliseconds: 520),
      (_) => widget.onDelta(step),
    );
  }

  void _stopHold() {
    _repeatTimer?.cancel();
    _repeatTimer = null;
  }

  String _shortAttackerTag(int attackerIdx) {
    final rawName =
        (attackerIdx >= 0 && attackerIdx < widget.playerNames.length)
        ? widget.playerNames[attackerIdx].trim()
        : '';
    if (rawName.isEmpty) return 'J${attackerIdx + 1}';
    final jogadorMatch = RegExp(
      r'^Jogador\s+(\d+)$',
      caseSensitive: false,
    ).firstMatch(rawName);
    if (jogadorMatch != null) {
      return 'J${jogadorMatch.group(1)}';
    }
    return rawName.length > 4 ? rawName.substring(0, 4) : rawName;
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final maxCmdr = [
      ...state.commanderDamage.values,
      ...state.partnerDamage.values,
    ].fold<int>(0, (a, b) => a > b ? a : b);
    final lethal = state.life <= 0 || state.poison >= 10 || maxCmdr >= 21;
    final totalMana = state.manaPool.values.fold<int>(0, (a, b) => a + b);

    final fab = widget.fabAlignment;
    final back = widget.backButtonAlignment;
    final fabOnTop = fab != null && fab.y < 0;
    final fabOnBottom = fab != null && fab.y > 0;
    final fabOnLeftCenter = fab != null && fab.x < 0;
    final fabOnRightCenter = fab != null && fab.x > 0;

    final topInset = fabOnTop ? 34.0 : 6.0;
    final bottomInset = fabOnBottom ? 34.0 : 4.0;
    final headerLeft = fabOnLeftCenter
        ? (back == Alignment.topLeft ? 44.0 : 34.0)
        : (back == Alignment.topLeft ? 44.0 : 8.0);
    final headerRight = fabOnRightCenter
        ? (back == Alignment.topRight ? 44.0 : 34.0)
        : (back == Alignment.topRight ? 44.0 : 8.0);
    final footerLeft = fabOnLeftCenter
        ? (back == Alignment.bottomLeft ? 44.0 : 34.0)
        : (back == Alignment.bottomLeft ? 44.0 : 8.0);
    final footerRight = fabOnRightCenter
        ? (back == Alignment.bottomRight ? 44.0 : 34.0)
        : (back == Alignment.bottomRight ? 44.0 : 8.0);
    final lifeLeftInset = fabOnLeftCenter ? 28.0 : 0.0;
    final lifeRightInset = fabOnRightCenter ? 28.0 : 0.0;

    final rawArt = state.commanderArtUri?.trim();
    final effectiveArtUri = (rawArt != null && rawArt.isNotEmpty)
        ? rawArt
        : deriveArtCropFromImageUri(state.commanderImageUri);
    final hasArt = effectiveArtUri != null && effectiveArtUri.isNotEmpty;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      margin: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: widget.isRoulette
            ? AppTheme.accent.withValues(alpha: 0.38)
            : widget.crownHover
            ? AppTheme.accent.withValues(alpha: 0.25)
            : lethal
            ? const Color(0xFF2A1414)
            : state.color,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (widget.isRoulette ||
                  widget.isStarting ||
                  widget.isMonarch ||
                  widget.crownHover)
              ? AppTheme.accent
              : Colors.white.withValues(alpha: 0.14),
          width: widget.isRoulette
              ? 3.5
              : (widget.isMonarch || widget.isStarting)
              ? 3
              : 1,
        ),
        boxShadow: widget.isMonarch
            ? [
                BoxShadow(
                  color: AppTheme.accent.withValues(alpha: 0.32),
                  blurRadius: 12,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: Stack(
        children: [
          if (hasArt)
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      effectiveArtUri,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: lethal ? 0.72 : 0.56),
                            Colors.black.withValues(alpha: lethal ? 0.64 : 0.44),
                            Colors.black.withValues(alpha: lethal ? 0.78 : 0.64),
                          ],
                        ),
                      ),
                    ),
                    if (widget.isRoulette || widget.crownHover || lethal)
                      ColoredBox(
                        color: widget.isRoulette
                            ? AppTheme.accent.withValues(alpha: 0.34)
                            : widget.crownHover
                            ? AppTheme.accent.withValues(alpha: 0.24)
                            : const Color(0xFF2A1414).withValues(alpha: 0.48),
                      ),
                  ],
                ),
              ),
            ),
          Positioned.fill(
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onDelta(-1),
                    onLongPressStart: (_) => _startHold(-5),
                    onLongPressEnd: (_) => _stopHold(),
                    onLongPressCancel: _stopHold,
                    child: const Center(
                      child: Icon(
                        Icons.remove,
                        size: 32,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onDelta(1),
                    onLongPressStart: (_) => _startHold(5),
                    onLongPressEnd: (_) => _stopHold(),
                    onLongPressCancel: _stopHold,
                    child: const Center(
                      child: Icon(Icons.add, size: 32, color: Colors.white70),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, quadrantConstraints) {
                    final compactVertical = quadrantConstraints.maxHeight < 150;
                    final maxActionBtnHeight = compactVertical ? 28.0 : 44.0;
                    return Column(
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            headerLeft,
                            topInset,
                            headerRight,
                            0,
                          ),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final showBalanceSpacer =
                                  widget.onRotate != null &&
                                  constraints.maxWidth >= 150;
                              return Row(
                                children: [
                                  if (showBalanceSpacer)
                                    SizedBox(width: compactVertical ? 28 : 40),
                                  Expanded(
                                    child: Center(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(
                                              alpha: hasArt ? 0.48 : 0.28,
                                            ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (widget.isStarting)
                                                Container(
                                                  margin: const EdgeInsets.only(
                                                    right: 5,
                                                  ),
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 5,
                                                    vertical: 1.5,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: AppTheme.accent,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      8,
                                                    ),
                                                  ),
                                                  child: const Text(
                                                    'COMEÇA',
                                                    style: TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.w800,
                                                      color:
                                                          AppTheme.background,
                                                    ),
                                                  ),
                                                ),
                                              if (widget.isMonarch)
                                                Draggable<int>(
                                                  data: widget.playerIndex,
                                                  feedback:
                                                      const MonarchDragFeedback(),
                                                  child: Container(
                                                    margin:
                                                        const EdgeInsets.only(
                                                      right: 5,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 1.5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: AppTheme.accent,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        10,
                                                      ),
                                                    ),
                                                    child: const Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          Icons
                                                              .workspace_premium,
                                                          size: 13,
                                                          color: AppTheme
                                                              .background,
                                                        ),
                                                        SizedBox(width: 3),
                                                        Text(
                                                          'MONARCA',
                                                          style: TextStyle(
                                                            fontSize: 9.5,
                                                            fontWeight:
                                                                FontWeight.w900,
                                                            color: AppTheme
                                                                .background,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ConstrainedBox(
                                                constraints:
                                                    const BoxConstraints(
                                                  maxWidth: 160,
                                                ),
                                                child: InkWell(
                                                  onTap: widget.onRename,
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 2,
                                                    ),
                                                    child: Text(
                                                      state.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: Colors.white,
                                                        fontSize: 13,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (widget.onRotate != null)
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: maxActionBtnHeight,
                                        maxHeight: maxActionBtnHeight,
                                      ),
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: IconButton(
                                          style: IconButton.styleFrom(
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                            minimumSize: const Size(44, 44),
                                            padding: const EdgeInsets.all(8),
                                          ),
                                          tooltip: 'Girar painel',
                                          onPressed: widget.onRotate,
                                          icon: const Icon(
                                            Icons.screen_rotation_alt,
                                            size: 16,
                                            color: Colors.white54,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ),
                        Expanded(
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Padding(
                                    padding: EdgeInsets.only(
                                      left: lifeLeftInset,
                                      right: lifeRightInset,
                                    ),
                                    child: LayoutBuilder(
                                      builder: (context, constraints) => Center(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (state.recentDelta != 0)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: Colors.black54,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                    10,
                                                  ),
                                                ),
                                                child: Text(
                                                  state.recentDelta > 0
                                                      ? '+${state.recentDelta}'
                                                      : '${state.recentDelta}',
                                                  style: TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.bold,
                                                    color: state.recentDelta > 0
                                                        ? Colors.greenAccent
                                                        : Colors.redAccent,
                                                  ),
                                                ),
                                              ),
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  '${state.life}',
                                                  style: TextStyle(
                                                    fontSize: 64,
                                                    fontWeight: FontWeight.w800,
                                                    color: Colors.white,
                                                    shadows: hasArt
                                                        ? const [
                                                            Shadow(
                                                              color: Colors
                                                                  .black87,
                                                              blurRadius: 10,
                                                            ),
                                                          ]
                                                        : null,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (widget
                                                .activeTriggerFlags
                                                .isNotEmpty) ...[
                                              const SizedBox(height: 6),
                                              ConstrainedBox(
                                                constraints: BoxConstraints(
                                                  maxWidth:
                                                      (constraints.maxWidth -
                                                              24)
                                                          .clamp(
                                                            80.0,
                                                            double.infinity,
                                                          ),
                                                  maxHeight:
                                                      (constraints.maxHeight *
                                                              0.38)
                                                          .clamp(24.0, 110.0),
                                                ),
                                                child: ClipRect(
                                                  child:
                                                      ActiveTriggerFlagsWrap(
                                                    flags: widget
                                                        .activeTriggerFlags,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (widget.onTriggerPakal != null)
                                Positioned(
                                  top: 4,
                                  right: fabOnRightCenter ? 36.0 : 12.0,
                                  child: Tooltip(
                                    message: widget.onPickAchievement != null
                                        ? '${widget.pinnedAchievement?.title ?? 'PAKAL!!!'} (segure para trocar)'
                                        : (widget.pinnedAchievement?.title ??
                                              'PAKAL!!!'),
                                    child: Material(
                                      key: const ValueKey(
                                        'companion_pakal_button',
                                      ),
                                      color: Colors.black.withValues(
                                        alpha: 0.56,
                                      ),
                                      shape: CircleBorder(
                                        side: BorderSide(
                                          color: AppTheme.accent,
                                          width: compactVertical ? 1.4 : 1.8,
                                        ),
                                      ),
                                      elevation: 3,
                                      child: InkWell(
                                        onTap: widget.onTriggerPakal,
                                        onLongPress: widget.onPickAchievement,
                                        customBorder: const CircleBorder(),
                                        child: SizedBox(
                                          width: compactVertical ? 40.0 : 56.0,
                                          height: compactVertical ? 40.0 : 56.0,
                                          child:
                                              (widget.pinnedAchievement ==
                                                      null ||
                                                  widget
                                                          .pinnedAchievement!
                                                          .id ==
                                                      AchievementCatalog
                                                          .pakalId)
                                              ? Column(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.center,
                                                  children: [
                                                    Text(
                                                      '🐔',
                                                      style: TextStyle(
                                                        fontSize:
                                                            compactVertical
                                                            ? 14
                                                            : 20,
                                                        height: 1.0,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 1),
                                                    Text(
                                                      'PAKAL!!!',
                                                      style: TextStyle(
                                                        fontSize:
                                                            compactVertical
                                                            ? 7.0
                                                            : 9.0,
                                                        color: AppTheme.accent,
                                                        fontWeight:
                                                            FontWeight.w900,
                                                        height: 1.0,
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 4,
                                                      ),
                                                  child: Column(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    children: [
                                                      Icon(
                                                        Icons.emoji_events,
                                                        size: compactVertical
                                                            ? 15
                                                            : 20,
                                                        color: AppTheme.accent,
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Text(
                                                        widget
                                                            .pinnedAchievement!
                                                            .title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                          fontSize:
                                                              compactVertical
                                                              ? 6.5
                                                              : 8.0,
                                                          color:
                                                              AppTheme.accent,
                                                          fontWeight:
                                                              FontWeight.w800,
                                                          height: 1.0,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            footerLeft,
                            0,
                            footerRight,
                            bottomInset,
                          ),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final hasBadges = state.poison > 0 ||
                                  state.commanderTax > 0 ||
                                  maxCmdr > 0 ||
                                  totalMana > 0;
                              final actionButtons = ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: maxActionBtnHeight,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(44, 44),
                                          padding: const EdgeInsets.all(8),
                                        ),
                                        tooltip: 'Reserva de mana',
                                        onPressed: widget.onOpenMana,
                                        icon: Icon(
                                          Icons.water_drop_outlined,
                                          size: 18,
                                          color: totalMana > 0
                                              ? AppTheme.accent
                                              : Colors.white70,
                                        ),
                                      ),
                                      IconButton(
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(44, 44),
                                          padding: const EdgeInsets.all(8),
                                        ),
                                        tooltip: 'Puxar / alternar Monarca',
                                        onPressed: widget.onClaimMonarch,
                                        icon: Icon(
                                          Icons.workspace_premium,
                                          size: 18,
                                          color: widget.isMonarch
                                              ? AppTheme.accent
                                              : Colors.white54,
                                        ),
                                      ),
                                      IconButton(
                                        style: IconButton.styleFrom(
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                          minimumSize: const Size(44, 44),
                                          padding: const EdgeInsets.all(8),
                                        ),
                                        tooltip:
                                            'Contadores e dano de comandante',
                                        onPressed: widget.onOpenCounters,
                                        icon: const Icon(
                                          Icons.tune,
                                          size: 18,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                              if (!hasBadges) {
                                return Align(
                                  alignment: Alignment.centerRight,
                                  child: actionButtons,
                                );
                              }
                              return Row(
                                children: [
                                  Expanded(
                                    child: Wrap(
                                      spacing: 4,
                                      runSpacing: 2,
                                      children: [
                                        if (state.poison > 0)
                                          _MiniBadge('☣ ${state.poison}'),
                                        if (state.commanderTax > 0)
                                          _MiniBadge(
                                            'Tax +${state.commanderTax}',
                                          ),
                                        for (final e
                                            in state.commanderDamage.entries)
                                          if (e.value > 0)
                                            _MiniBadge(
                                              'Cmdr ${_shortAttackerTag(e.key)}:${e.value}',
                                            ),
                                        for (final e
                                            in state.partnerDamage.entries)
                                          if (e.value > 0)
                                            _MiniBadge(
                                              'Cmdr ${_shortAttackerTag(e.key)}:${e.value}',
                                            ),
                                        if (totalMana > 0)
                                          for (final e in state.manaPool.entries)
                                            if (e.value > 0)
                                              _MiniBadge('${e.key}:${e.value}'),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: constraints.maxWidth * 0.65,
                                    ),
                                    child: actionButtons,
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CommanderDamageRow extends StatelessWidget {
  const _CommanderDamageRow({
    required this.label,
    required this.isSelf,
    required this.showPartner,
    required this.damage,
    required this.partnerDamage,
    required this.onDelta,
    required this.onPartnerDelta,
  });

  final String label;
  final bool isSelf;
  final bool showPartner;
  final int damage;
  final int partnerDamage;
  final ValueChanged<int> onDelta;
  final ValueChanged<int> onPartnerDelta;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: isSelf
            ? AppTheme.accent.withValues(alpha: 0.14)
            : AppTheme.background.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(10),
        border: isSelf
            ? Border.all(color: AppTheme.accent.withValues(alpha: 0.5))
            : null,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                isSelf ? Icons.person : Icons.shield_outlined,
                size: 16,
                color: isSelf ? AppTheme.accent : AppTheme.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: isSelf ? FontWeight.w700 : FontWeight.w500,
                    color: isSelf ? AppTheme.accent : AppTheme.foreground,
                  ),
                ),
              ),
              _SmallDamageStepper(value: damage, onDelta: onDelta),
            ],
          ),
          if (showPartner)
            Row(
              children: [
                const SizedBox(width: 22),
                Expanded(
                  child: Text(
                    'Parceiro',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: AppTheme.muted),
                  ),
                ),
                _SmallDamageStepper(
                  value: partnerDamage,
                  onDelta: onPartnerDelta,
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _SmallDamageStepper extends StatelessWidget {
  const _SmallDamageStepper({required this.value, required this.onDelta});
  final int value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: value <= 0 ? null : () => onDelta(-1),
          icon: const Icon(Icons.remove_circle_outline, size: 20),
        ),
        Text(
          '$value',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: value >= 21 ? Colors.redAccent : AppTheme.foreground,
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          onPressed: () => onDelta(1),
          icon: const Icon(Icons.add_circle_outline, size: 20),
        ),
      ],
    );
  }
}

class _ManaPoolTile extends StatelessWidget {
  const _ManaPoolTile({
    required this.code,
    required this.value,
    required this.onDelta,
  });

  final String code;
  final int value;
  final ValueChanged<int> onDelta;

  @override
  Widget build(BuildContext context) {
    final bg = switch (code) {
      'W' => const Color(0xFFF8F3D4),
      'U' => const Color(0xFF7CC4FA),
      'B' => const Color(0xFF9E8FB2),
      'R' => const Color(0xFFF27D65),
      'G' => const Color(0xFF7ED18C),
      _ => const Color(0xFFB0BEC5),
    };
    return Container(
      width: 100,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: value > 0 ? bg : Colors.white12,
          width: value > 0 ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: bg,
            child: Text(
              code,
              style: const TextStyle(
                color: Colors.black,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: value <= 0 ? null : () => onDelta(-1),
                icon: const Icon(Icons.remove, size: 18),
              ),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                onPressed: () => onDelta(1),
                icon: const Icon(Icons.add, size: 18),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black38,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }
}

class _CounterStepper extends StatelessWidget {
  const _CounterStepper({
    required this.label,
    required this.value,
    required this.onChanged,
    this.step = 1,
    this.dangerAt,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final int step;
  final int? dangerAt;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              onPressed: value <= 0 ? null : () => onChanged(value - step),
              icon: const Icon(Icons.remove, size: 18),
            ),
            Text(
              '$value',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: dangerAt != null && value >= dangerAt!
                    ? Colors.redAccent
                    : AppTheme.foreground,
              ),
            ),
            IconButton(
              onPressed: () => onChanged(value + step),
              icon: const Icon(Icons.add, size: 18),
            ),
          ],
        ),
      ],
    );
  }
}

class _CoinFlipDialog extends StatefulWidget {
  const _CoinFlipDialog({required this.random});

  final Random random;

  @override
  State<_CoinFlipDialog> createState() => _CoinFlipDialogState();
}

class _CoinFlipDialogState extends State<_CoinFlipDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late bool _isHeads;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _done = true);
        }
      });
    _flip();
  }

  void _flip() {
    setState(() {
      _isHeads = widget.random.nextBool();
      _done = false;
    });
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final resultLabel = _isHeads ? 'Cara' : 'Coroa';
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      title: const Text('Cara ou Coroa', textAlign: TextAlign.center),
      content: SizedBox(
        height: 190,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = Curves.easeOutCubic.transform(_controller.value);
                final turns = _isHeads ? 6.0 : 5.0; // half-turn ends on Coroa
                final angle = t * turns * pi;
                final showingFront = cos(angle) >= 0;
                final lift = sin(t * pi) * 0.25;
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.002)
                    ..scaleByDouble(1.0 + lift, 1.0 + lift, 1.0 + lift, 1.0)
                    ..rotateX(angle),
                  child: Container(
                    width: 112,
                    height: 112,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: showingFront
                            ? [const Color(0xFFFDE047), const Color(0xFFCA8A04)]
                            : [const Color(0xFFE2E8F0), const Color(0xFF64748B)],
                      ),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.7),
                        width: 4,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.rotationX(showingFront ? 0 : pi),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              showingFront
                                  ? Icons.workspace_premium
                                  : Icons.shield_outlined,
                              size: 32,
                              color: Colors.black87,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              showingFront ? 'CARA' : 'COROA',
                              style: const TextStyle(
                                color: Colors.black87,
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 18),
            Text(
              _done ? 'Resultado: $resultLabel!' : 'Girando moeda...',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: _done ? AppTheme.accent : AppTheme.muted,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _flip,
          child: const Text('Jogar de novo'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, resultLabel),
          child: const Text('OK'),
        ),
      ],
    );
  }
}

class _DiceMenuAction {
  const _DiceMenuAction({
    required this.id,
    required this.label,
    required this.badge,
    this.asset,
    this.icon,
    this.active = false,
    this.enabled = true,
  });

  final String id;
  final String label;
  final String badge;
  final String? asset;
  final IconData? icon;
  final bool active;
  final bool enabled;
}

class _DiceMenuTile extends StatelessWidget {
  const _DiceMenuTile({
    required this.action,
    required this.onTap,
  });

  final _DiceMenuAction action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = action.active
        ? Colors.greenAccent.withValues(alpha: 0.75)
        : AppTheme.accent.withValues(alpha: 0.24);
    final badgeBg = action.active
        ? Colors.greenAccent.withValues(alpha: 0.16)
        : AppTheme.background.withValues(alpha: 0.55);
    final badgeFg = action.active ? Colors.greenAccent : AppTheme.muted;

    return Opacity(
      opacity: action.enabled ? 1.0 : 0.48,
      child: Material(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          splashColor: AppTheme.accent.withValues(alpha: 0.18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: borderColor,
                width: action.active ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (action.icon != null)
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: Icon(
                        action.icon,
                        color: AppTheme.accent,
                        size: 26,
                      ),
                    ),
                  )
                else if (action.asset != null)
                  Image.asset(
                    action.asset!,
                    width: 40,
                    height: 40,
                    filterQuality: FilterQuality.medium,
                  ),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppTheme.foreground,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    action.badge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: badgeFg,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ControllerScope extends StatefulWidget {
  const _ControllerScope({
    required this.onDispose,
    required this.builder,
  });

  final VoidCallback onDispose;
  final WidgetBuilder builder;

  @override
  State<_ControllerScope> createState() => _ControllerScopeState();
}

class _ControllerScopeState extends State<_ControllerScope> {
  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _PendingPlayerPatch {
  int lifeDelta = 0;
  int poisonDelta = 0;
  int commanderTaxDelta = 0;
  int energyDelta = 0;
  final Map<int, int> commanderDamageDeltas = {};
  final Map<int, int> partnerDamageDeltas = {};
  final Map<String, int> manaPoolDeltas = {};
  Map<String, int>? manaPoolReplace;
  String? name;
  bool hasPartnerSet = false;
  bool hasPartner = false;
  bool commanderSet = false;
  String? commanderName;
  String? commanderImageUri;
  String? commanderArtUri;
  bool deckNameSet = false;
  String? deckName;

  bool get isEmpty =>
      lifeDelta == 0 &&
      poisonDelta == 0 &&
      commanderTaxDelta == 0 &&
      energyDelta == 0 &&
      commanderDamageDeltas.values.every((v) => v == 0) &&
      partnerDamageDeltas.values.every((v) => v == 0) &&
      manaPoolDeltas.values.every((v) => v == 0) &&
      manaPoolReplace == null &&
      name == null &&
      !hasPartnerSet &&
      !commanderSet &&
      !deckNameSet;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{};
    if (name != null) map['name'] = name;
    if (lifeDelta != 0) map['life_delta'] = lifeDelta;
    if (poisonDelta != 0) map['poison_delta'] = poisonDelta;
    if (commanderTaxDelta != 0) map['commander_tax_delta'] = commanderTaxDelta;
    if (energyDelta != 0) map['energy_delta'] = energyDelta;
    if (hasPartnerSet) map['has_partner'] = hasPartner;
    if (commanderSet) {
      map['commander_name'] = commanderName ?? '';
      map['commander_image_uri'] = commanderImageUri ?? '';
      map['commander_art_uri'] = commanderArtUri ?? '';
    }
    if (deckNameSet) {
      map['deck_name'] = deckName ?? '';
    }
    final cmdDeltas = <String, int>{
      for (final e in commanderDamageDeltas.entries)
        if (e.value != 0) e.key.toString(): e.value,
    };
    if (cmdDeltas.isNotEmpty) map['commander_damage_delta'] = cmdDeltas;
    final partDeltas = <String, int>{
      for (final e in partnerDamageDeltas.entries)
        if (e.value != 0) e.key.toString(): e.value,
    };
    if (partDeltas.isNotEmpty) map['partner_damage_delta'] = partDeltas;
    if (manaPoolReplace != null) {
      map['mana_pool'] = Map<String, int>.from(manaPoolReplace!);
    } else {
      final manaDeltas = <String, int>{
        for (final e in manaPoolDeltas.entries)
          if (e.value != 0) e.key: e.value,
      };
      if (manaDeltas.isNotEmpty) map['mana_pool_delta'] = manaDeltas;
    }
    return map;
  }

  void prependFailed(_PendingPlayerPatch older) {
    lifeDelta += older.lifeDelta;
    poisonDelta += older.poisonDelta;
    commanderTaxDelta += older.commanderTaxDelta;
    energyDelta += older.energyDelta;

    for (final entry in older.commanderDamageDeltas.entries) {
      final sum = (commanderDamageDeltas[entry.key] ?? 0) + entry.value;
      if (sum == 0) {
        commanderDamageDeltas.remove(entry.key);
      } else {
        commanderDamageDeltas[entry.key] = sum;
      }
    }
    for (final entry in older.partnerDamageDeltas.entries) {
      final sum = (partnerDamageDeltas[entry.key] ?? 0) + entry.value;
      if (sum == 0) {
        partnerDamageDeltas.remove(entry.key);
      } else {
        partnerDamageDeltas[entry.key] = sum;
      }
    }

    if (manaPoolReplace == null) {
      if (older.manaPoolReplace != null) {
        final merged = Map<String, int>.from(older.manaPoolReplace!);
        for (final entry in manaPoolDeltas.entries) {
          merged[entry.key] = max(0, (merged[entry.key] ?? 0) + entry.value);
        }
        manaPoolReplace = merged;
        manaPoolDeltas.clear();
      } else {
        for (final entry in older.manaPoolDeltas.entries) {
          final sum = (manaPoolDeltas[entry.key] ?? 0) + entry.value;
          if (sum == 0) {
            manaPoolDeltas.remove(entry.key);
          } else {
            manaPoolDeltas[entry.key] = sum;
          }
        }
      }
    }

    name ??= older.name;
    if (!hasPartnerSet && older.hasPartnerSet) {
      hasPartnerSet = true;
      hasPartner = older.hasPartner;
    }
    if (!commanderSet && older.commanderSet) {
      commanderSet = true;
      commanderName = older.commanderName;
      commanderImageUri = older.commanderImageUri;
      commanderArtUri = older.commanderArtUri;
    }
    if (!deckNameSet && older.deckNameSet) {
      deckNameSet = true;
      deckName = older.deckName;
    }
  }
}

class _MatchLogEntry {
  _MatchLogEntry({
    required this.at,
    required this.summary,
    this.coalescedPlayerIdx,
    this.coalescedKind,
    this.coalescedDelta = 0,
    this.startValue = 0,
    this.endValue = 0,
  });

  final DateTime at;
  String summary;
  int? coalescedPlayerIdx;
  String? coalescedKind;
  int coalescedDelta;
  int startValue;
  int endValue;
}

class _PendingRoomChanges {
  bool fullReset = false;
  bool monarchChanged = false;
  int? monarchIndex;
  bool startingPlayerChanged = false;
  int? startingPlayer;
  Map<String, dynamic>? soundEvent;
  Map<String, dynamic>? tableEvent;
  Map<String, dynamic>? reportedMatch;
  final Map<int, _PendingPlayerPatch> players = {};

  bool get isEmpty =>
      !fullReset &&
      !monarchChanged &&
      !startingPlayerChanged &&
      soundEvent == null &&
      tableEvent == null &&
      reportedMatch == null &&
      players.values.every((p) => p.isEmpty);

  void clear() {
    fullReset = false;
    monarchChanged = false;
    monarchIndex = null;
    startingPlayerChanged = false;
    startingPlayer = null;
    soundEvent = null;
    tableEvent = null;
    reportedMatch = null;
    players.clear();
  }

  _PendingPlayerPatch player(int index) =>
      players.putIfAbsent(index, _PendingPlayerPatch.new);

  _PendingRoomChanges takeSnapshot() {
    final copy = _PendingRoomChanges()
      ..fullReset = fullReset
      ..monarchChanged = monarchChanged
      ..monarchIndex = monarchIndex
      ..startingPlayerChanged = startingPlayerChanged
      ..startingPlayer = startingPlayer
      ..soundEvent = soundEvent == null
          ? null
          : Map<String, dynamic>.from(soundEvent!)
      ..tableEvent = tableEvent == null
          ? null
          : Map<String, dynamic>.from(tableEvent!)
      ..reportedMatch = reportedMatch == null
          ? null
          : Map<String, dynamic>.from(reportedMatch!);
    for (final entry in players.entries) {
      if (!entry.value.isEmpty) {
        copy.players[entry.key] = entry.value;
      }
    }
    fullReset = false;
    monarchChanged = false;
    monarchIndex = null;
    startingPlayerChanged = false;
    startingPlayer = null;
    soundEvent = null;
    tableEvent = null;
    reportedMatch = null;
    players.clear();
    return copy;
  }

  void restoreFailedBatch(_PendingRoomChanges failed) {
    if (failed.fullReset) fullReset = true;
    if (!monarchChanged && failed.monarchChanged) {
      monarchChanged = true;
      monarchIndex = failed.monarchIndex;
    }
    if (!startingPlayerChanged && failed.startingPlayerChanged) {
      startingPlayerChanged = true;
      startingPlayer = failed.startingPlayer;
    }
    soundEvent ??= failed.soundEvent == null
        ? null
        : Map<String, dynamic>.from(failed.soundEvent!);
    tableEvent ??= failed.tableEvent == null
        ? null
        : Map<String, dynamic>.from(failed.tableEvent!);
    reportedMatch ??= failed.reportedMatch == null
        ? null
        : Map<String, dynamic>.from(failed.reportedMatch!);
    for (final entry in failed.players.entries) {
      if (!entry.value.isEmpty) {
        player(entry.key).prependFailed(entry.value);
      }
    }
  }

  Map<String, dynamic>? toPatchJson() {
    if (fullReset || isEmpty) return null;
    final nonEmpty = <int, Map<String, dynamic>>{};
    for (final entry in players.entries) {
      final pJson = entry.value.toJson();
      if (pJson.isNotEmpty) nonEmpty[entry.key] = pJson;
    }
    if (nonEmpty.length == 1 &&
        !monarchChanged &&
        !startingPlayerChanged &&
        soundEvent == null &&
        tableEvent == null &&
        reportedMatch == null) {
      final only = nonEmpty.entries.single;
      return {
        'player_index': only.key,
        'player_patch': only.value,
      };
    }
    final patch = <String, dynamic>{};
    if (monarchChanged) {
      patch['monarch_index'] = monarchIndex;
    }
    if (startingPlayerChanged) {
      patch['starting_player'] = startingPlayer;
    }
    if (soundEvent != null) {
      patch['sound_event'] = Map<String, dynamic>.from(soundEvent!);
    }
    if (tableEvent != null) {
      patch['table_event'] = Map<String, dynamic>.from(tableEvent!);
    }
    if (reportedMatch != null) {
      patch['reported_match'] = Map<String, dynamic>.from(reportedMatch!);
    }
    if (nonEmpty.isNotEmpty) {
      patch['players'] = {
        for (final e in nonEmpty.entries) e.key.toString(): e.value,
      };
    }
    return patch.isEmpty ? null : patch;
  }
}
