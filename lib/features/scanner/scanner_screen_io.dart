import 'scan_diagnostic_export.dart';
import 'scanner_result_card.dart';
import '../../core/scan_performance.dart';
import '../../recognition/batch_print_preference.dart';
import 'print_choice_badge.dart';
import '../../data/scan_decision_journal.dart';
import '../../data/official_images.dart';
import '../../data/edition_library.dart';
import '../../data/local_catalog.dart';
import '../../data/catalog_distribution.dart';
import '../../recognition/memory_capture.dart';
import 'catalog_screen.dart';
import '../../data/api_cache.dart';
import '../../recognition/screen_awake.dart';
import '../../recognition/scan_profile.dart';
import '../../recognition/ocr_language.dart';
import '../../recognition/visual_experiment.dart';
import 'edition_library_screen.dart';

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/collection_store.dart';
import '../../data/scryfall_client.dart';
import '../../recognition/ocr_service.dart';
import '../../recognition/print_resolver.dart';
import '../../recognition/quick_scan_gate.dart';
import '../../recognition/scan_feedback.dart';
import '../../recognition/scan_telemetry.dart';
import '../../recognition/evidence.dart';
import '../../recognition/foil_detector.dart';
import '../../domain/scan_draft.dart';
import '../../domain/card_print.dart';
import '../../domain/deck.dart';
import 'session_review_screen.dart';
import '../../recognition/frame_quality.dart';
import '../../recognition/printed_name_index.dart';
import '../../domain/collection_card.dart';
import '../cards/search_screen.dart';
import '../cards/recognition_screen.dart';
import '../cards/confirmation_screen.dart';
import '../shared/card_widgets.dart';

Uint8List? sessionThumbnail(Uint8List bytes) {
  if (bytes.length < 16) return null;
  img.Image? photo;
  try {
    photo = img.decodeImage(bytes);
  } on RangeError {
    return null;
  }
  return photo == null
      ? null
      : Uint8List.fromList(
          img.encodeJpg(img.copyResize(photo, width: 252), quality: 65),
        );
}

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    required this.store,
    required this.api,
    this.quick = false,
    this.ocr,
    this.targetDeckId,
    this.targetDeckName,
    this.targetDeckZone = DeckZone.mainboard,
  });
  final CollectionStore store;
  final ScryfallClient api;
  final bool quick;
  final OcrService? ocr;
  final int? targetDeckId;
  final String? targetDeckName;
  final DeckZone targetDeckZone;

  @visibleForTesting
  static void resetCameraCache() => _ScannerScreenState._resetCameraCache();

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  static const List<double> _zoomPresets = [1.0, 1.5, 2.0];
  static List<CameraDescription>? _cachedCameras;
  static Future<List<CameraDescription>>? _camerasInFlight;

  static Future<List<CameraDescription>> _loadCameras() async {
    final cached = _cachedCameras;
    if (cached != null) return cached;
    final running = _camerasInFlight ??= availableCameras().whenComplete(() {
      _camerasInFlight = null;
    });
    final cameras = await running;
    if (cameras.isNotEmpty) _cachedCameras = cameras;
    return cameras;
  }

  static void _resetCameraCache() {
    _cachedCameras = null;
    _camerasInFlight = null;
  }

  static CameraDescription _selectPrimaryRearCamera(
    List<CameraDescription> cameras,
  ) {
    final rear = cameras
        .where((c) => c.lensDirection == CameraLensDirection.back)
        .toList();
    if (rear.isEmpty) return cameras.first;
    for (final camera in rear) {
      if (camera.name == '0') return camera;
    }
    return rear.first;
  }

  CameraController? _camera;
  double _minZoom = 1.0, _maxZoom = 1.0, _zoom = 1.0;
  List<double> _zoomOptions = const [];
  late final _ocr = widget.ocr ?? OcrService();
  bool _copySaving = false;
  bool _metadataSaving = false;
  String? _actionNotice;
  Timer? _actionNoticeTimer;
  void _showActionNotice(String message) {
    _actionNoticeTimer?.cancel();
    setState(() => _actionNotice = message);
    _actionNoticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _actionNotice = null);
    });
  }

  bool get _working => _busy || _copySaving || _metadataSaving;
  bool _busy = false, _torch = false, _routePaused = false, _foreground = true;
  bool _userPaused = false, _focusRequested = false;
  bool _focusing = false;
  Duration _lastQualityTrace = Duration.zero;
  bool _automatic = false;
  bool _landscapeGuide = false;
  String? _batchSet;
  List<ScanDraft> _drafts = [];
  late final _library = EditionLibrary(widget.store);
  ScanProfile _profile = ScanProfile.balanced;
  OcrLanguage _ocrLanguage = OcrLanguage.automatic;
  ScanDraft? _copyNotice;
  Timer? _copyNoticeTimer;
  int _copyNoticeCount = 0;
  bool _undoCopySaving = false;
  String? _liveIdentity, _livePrintedTitle;
  Uint8List? _livePhoto;
  ScanDraft? _savingResult;
  int? _resultAttempt;
  bool get _unsavedResult => _liveIdentity != null || _savingResult != null;
  void _clearLiveResult() {
    _liveIdentity = _livePrintedTitle = null;
    _livePhoto = null;
    _savingResult = null;
  }

  void _discardLiveResult() {
    _clearLiveResult();
    _resultAttempt = null;
  }

  void _resultFrame(
    ScanPerformance? performance,
    int attempt, {
    bool saved = false,
  }) {
    if (performance == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _routePaused || _resultAttempt != attempt) return;
      performance.point('first_result_frame');
      if (saved) performance.point('saved_result_frame');
    });
  }

  Uint8List? _pendingPhoto;
  String? _pendingRecognizedName;
  bool _visualExperiment = false;
  bool _memoryFrames = true, _catalogEnabled = true, _memoryFaulted = false;
  bool _photoFallback = false;
  CameraFrame? _latestFrame;
  late final _catalog = LocalCatalog(widget.store);
  late final _distribution = CatalogDistribution(_catalog);
  bool get _useMemory =>
      _memoryFrames && !_memoryFaulted && _ocr.supportsMemoryFrames;
  String? _lastGateReason;
  Duration _lastGateTrace = Duration.zero;

  late final _visual = VisualExperiment(widget.store);
  int _sessionPhotoBytes = 0, _sessionCandidates = 0, _unresolvedCount = 0;
  void _measureSession() {
    _sessionPhotoBytes = _drafts.fold(0, (n, d) => n + (d.photo?.length ?? 0));
    _unresolvedCount = _drafts.where((d) => d.unresolved).length;
    _sessionCandidates = _drafts.fold(0, (n, d) => n + d.candidates.length);
  }

  bool? _awakeRequested;
  void _syncAwake() {
    final enabled = mounted && _foreground && !_userPaused && !_routePaused;
    if (_awakeRequested == enabled) return;
    _awakeRequested = enabled;
    unawaited(ScreenAwake.setEnabled(enabled));
  }

  void _setRoutePaused(bool value) {
    _routePaused = value;
    if (value) _clearCopyNotice();
    _syncAwake();
  }

  bool _sessionReady = false;
  bool _metadataStarted = false;
  bool _draftsLoaded = false;
  bool _profileEdited = false;
  bool _ocrLanguageEdited = false;
  Future<void>? _draftsFuture;
  bool _feedbackPending = false;
  bool _nextPrompt = false, _recovering = false;
  int _streamRecoveries = 0;
  Duration _retryAfter = Duration.zero;
  FrameSample? _latestSample;
  final _quality = FrameQualityGate();
  final _foilTracker = MultiFrameFoilTracker();
  PrintedNameIndex? _printedNames;
  final _clock = Stopwatch()..start();
  late final _traceSession = 'scanner-${DateTime.now().microsecondsSinceEpoch}';
  ScanAttemptTrace? _traceFeedback, _traceStreamSample, _traceNextCapture;
  Duration? _traceGuideEstimate;
  String? _traceEntryKind;
  bool _traceHadCard = false;

  void _traceEvent(String event, [Map<String, Object?> data = const {}]) {
    if (ScanTelemetry.enabled)
      ScanTelemetry.emit(event, {
        'session': _traceSession,
        'cycle': _sessionId,
        't_us': _clock.elapsedMicroseconds,
        ...data,
      });
  }

  void _clearTraceWaiting(String reason) {
    _traceEvent('waiting_cleared', {'reason': reason});
    _traceFeedback = _traceStreamSample = _traceNextCapture = null;
    _traceGuideEstimate = null;
    _traceEntryKind = null;
    _traceHadCard = false;
  }

  Duration _lastSample = Duration.zero;
  Duration? _guideEntry;
  bool _hadCard = false;
  bool _monitoring = false;
  String? _qualityError;
  final _gate = QuickScanGate();
  String _status = 'Posicione uma carta inteira dentro do guia.';
  int _generation = 0;
  int _sessionId = 0, _attemptId = 0;
  int _failedAttempts = 0;
  Future<void>? _captureInFlight;
  Timer? _timer;
  String? _error;
  Size? _viewport;
  Rect? _guide;

  @override
  void initState() {
    super.initState();
    _automatic = widget.quick;
    _traceEvent('scanner_session_start', {'quick': widget.quick});
    WidgetsBinding.instance.addObserver(this);
    _syncAwake();
    _initialize();
  }

  Future<void> _initialize() async {
    _startMetadataLoad();
    await _openCamera();
  }

  void _startMetadataLoad() {
    if (_metadataStarted) return;
    _metadataStarted = true;
    if (!widget.quick) _draftsLoaded = true;
    final draftsTask = widget.quick
        ? _loadInitialDrafts()
        : Future<void>.value();
    _draftsFuture = draftsTask;
    unawaited(_loadPrintedNames());
    unawaited(_loadLibraryAndVisual());
    unawaited(_loadDistribution());
    unawaited(
      Future.wait<void>([draftsTask, _loadPreferences()]).then(
        (_) {
          if (!mounted) return;
          _sessionReady = true;
        },
        onError: (Object _, StackTrace _) {
          _metadataStarted = false;
          _draftsFuture = null;
          if (!mounted) return;
          setState(
            () =>
                _error = 'Não foi possível recuperar a sessão. Tente novamente.',
          );
        },
      ),
    );
  }

  Future<void> _loadPrintedNames() async {
    try {
      final names = await PrintedNameIndex.load();
      if (!mounted) return;
      _printedNames = names;
      _traceEvent('printed_names_ready', {'aliases': names.aliasCount});
    } catch (_) {
      /* Original recognition remains available. */
    }
  }

  Future<void> _loadPreferences() async {
    try {
      final stored = await widget.store.readCache('mtg-local:scanner:profile');
      if (!mounted) return;
      if (stored != null && !_profileEdited) {
        setState(
          () => _profile = ScanProfile.values.firstWhere(
            (p) => p.name == stored.body,
            orElse: () => ScanProfile.balanced,
          ),
        );
      }
      final language = await widget.store.readCache(
        'mtg-local:scanner:ocr-language',
      );
      if (!mounted) return;
      if (!_ocrLanguageEdited) {
        setState(
          () => _ocrLanguage = OcrLanguage.values.firstWhere(
            (v) => v.name == language?.body,
            orElse: () => OcrLanguage.automatic,
          ),
        );
      }
    } catch (_) {
      /* Optional local metadata. */
    }
  }

  Future<void> _loadLibraryAndVisual() async {
    try {
      await _library.load();
      if (!mounted) return;
      await _visual.load(_library);
      if (mounted) setState(() {});
    } catch (_) {
      /* Optional local metadata. */
    }
  }

  Future<void> _loadDistribution() async {
    try {
      await _distribution.load();
      if (mounted) setState(() {});
    } catch (_) {
      /* Optional local metadata. */
    }
  }

  Future<void> _loadInitialDrafts() async {
    final drafts = await widget.store.loadScanDrafts();
    if (!mounted) return;
    _draftsLoaded = true;
    setState(() {
      _drafts = drafts;
      _measureSession();
      if (drafts.isNotEmpty) _gate.restore(drafts.last.identity);
      if (!_busy) {
        _status = drafts.isEmpty
            ? 'Aguarde o beep e troque a carta.'
            : 'Sessão recuperada. Continue ou toque em Revisar sessão.';
      }
    });
  }

  Future<ScanDraft?> _stage(
    Recognition recognition, {
    OcrReading? reading,
    CardEvidence? evidence,
    double? opticalFoilScore,
    bool manual = false,
    bool Function()? stillCurrent,
    ScanAttemptTrace? trace,
    ScanPerformance? performance,
  }) async {
    final candidates = recognition.candidates.map((c) => c.card).toList();
    if (candidates.isEmpty) return null;
    final selected = recognition.suggestedPrint;
    var foil = false;
    var etched = false;
    if (!manual) {
      if (selected != null) {
        final foilRes = resolveCardFinish(
          availableFinishes: selected.finishes,
          footerIndicatesFoil: evidence?.footerIndicatesFoil,
          opticalSpecularityScore: opticalFoilScore,
        );
        foil = foilRes.isFoil;
        etched = foilRes.isEtched;
      } else {
        final allExclusiveFoil = candidates.every(
          (c) =>
              !c.finishes.contains('nonfoil') &&
              (c.finishes.contains('foil') || c.finishes.contains('etched')),
        );
        final allExclusiveNonfoil = candidates.every(
          (c) =>
              c.finishes.contains('nonfoil') &&
              !c.finishes.contains('foil') &&
              !c.finishes.contains('etched'),
        );
        final supportsFoil = candidates.any(
          (c) => c.finishes.contains('foil') || c.finishes.contains('etched'),
        );
        if (allExclusiveNonfoil) {
          foil = false;
          etched = false;
        } else if (allExclusiveFoil) {
          foil = true;
          etched = candidates.every(
            (c) =>
                !c.finishes.contains('foil') && c.finishes.contains('etched'),
          );
        } else if (evidence?.footerIndicatesFoil == true && supportsFoil) {
          foil = true;
        } else if (evidence?.footerIndicatesFoil == null &&
            opticalFoilScore != null &&
            opticalFoilScore >= 0.55 &&
            supportsFoil) {
          foil = true;
        }
      }
    }
    final identity = [selected ?? candidates.first]
        .expand(
          (c) => [
            'print:${c.id}',
            if (c.oracleId.isNotEmpty) c.oracleId,
            'name:${canonicalName(c.name)}',
            'name:${canonicalName(c.displayName)}',
          ],
        )
        .toSet()
        .toList();
    if (!manual && !_gate.canAccept(identity)) {
      trace?.outcome = 'duplicate_rejected';
      trace?.mark('duplicate_rejected');
      _pendingPhoto = null;
      if (!mounted) return null;
      setState(
        () => _status =
            'Já lida. Troque a carta; para uma cópia igual, toque em +1 cópia igual.',
      );
      return null;
    }
    final stageTiming = Stopwatch()..start();
    final date = DateTime.now();
    final thumb = reading == null
        ? null
        : reading.thumbnail ??
              _pendingPhoto ??
              (reading.photo == null
                  ? null
                  : await compute(sessionThumbnail, reading.photo!));
    if (!mounted || (stillCurrent != null && !stillCurrent())) return null;
    final thumbnailMs = stageTiming.elapsedMilliseconds;
    final draft = ScanDraft(
      id: '${date.microsecondsSinceEpoch}',
      candidates: candidates,
      date: date,
      identity: identity,
      selected: selected,
      language: manual ? candidates.first.language : 'en',
      printedTitle: reading == null || selected == null
          ? null
          : _printedNames?.printedTitleFor(reading, selected.name),
      languageSource: manual ? 'manual' : 'default_en',
      printChoiceBasis: manual
          ? 'manual'
          : recognition.standardAssumed
          ? 'standard_assumed'
          : recognition.uniquePrintVerified
          ? 'unique_catalogue'
          : recognition.exactEvidence
          ? 'exact_footer'
          : null,
      recognizedName: reading == null
          ? null
          : CardEvidence.fromReading(reading, assumeEnglish: true).name,
      foil: foil,
      etched: etched,
      photo: thumb,
      needsPrintCheck: !manual && recognition.deferredPrintCheck,
      inferred:
          !manual &&
          !recognition.uniquePrintVerified &&
          !recognition.standardAssumed &&
          (!recognition.exactEvidence ||
              recognition.candidates.length > 1 ||
              recognition.stale),
    );
    if (stillCurrent != null && !stillCurrent()) return null;
    final writeTiming = Stopwatch()..start();
    if (performance != null) setState(() => _savingResult = draft);
    performance?.point('first_result');
    if (performance != null) _resultFrame(performance, _resultAttempt!);
    trace?.mark('persist_start', {'candidate_count': candidates.length});
    await widget.store.saveScanDraft(draft);
    trace?.draftId = draft.id;
    trace?.mark('persist_finish', {'photo_bytes': thumb?.length ?? 0});
    debugPrint(
      'MTG_SCAN session=$_sessionId attempt=$_attemptId thumbnail=${thumbnailMs}ms persist=${writeTiming.elapsedMilliseconds}ms photo_bytes=${thumb?.length ?? 0} candidates=${candidates.length} ${OfficialImages.cache.diagnostics}',
    );
    if (stillCurrent != null && !stillCurrent()) {
      await widget.store.removeScanDraft(draft.id);
      trace?.outcome = 'discarded_after_write';
      trace?.mark('discarded_after_write');
      return null;
    }
    OfficialImages.prefetch([draft.selected?.thumbnailUri]);
    _gate.accept(identity, reading?.quality ?? _latestSample);
    if (trace != null) {
      trace.kept = true;
      trace.outcome = 'draft_kept';
      trace.mark('draft_kept', {
        'print_id': draft.selected?.id,
        'finish': draft.finish.name,
        'footer_foil': evidence?.footerIndicatesFoil,
        'optical_foil_score': opticalFoilScore,
        'inferred': draft.inferred,
        'print_choice_basis': draft.printChoiceBasis,
        'needs_print_check': draft.needsPrintCheck,
        'engine_ready': draft.ready,
      });
      if (draft.ready)
        trace.mark('print_engine_ready', {'print_id': draft.selected?.id});
      _traceGuideEstimate = null;
      _traceEntryKind = null;
    }
    if (trace == null)
      _traceEvent('manual_kept', {
        'draft_id': draft.id,
        'print_id': draft.selected?.id,
        'engine_ready': draft.ready,
      });
    if (!mounted) return null;
    setState(() {
      _drafts.add(draft);
      _clearLiveResult();
      if (draft.unresolved) _unresolvedCount++;
      _sessionPhotoBytes += draft.photo?.length ?? 0;
      _sessionCandidates += draft.candidates.length;
      _status = !draft.ready
          ? 'Leitura guardada; impressão pendente de revisão.'
          : '${selected!.displayName} lida. Próxima carta!';
    });
    if (performance != null)
      _resultFrame(performance, _resultAttempt!, saved: true);
    _pendingPhoto = null;
    _foilTracker.reset();
    _feedbackPending = true; // Emitido depois de retomar a câmera.
    _traceFeedback = trace;
    return draft;
  }

  Future<void> _saveUnresolved() async {
    if (_working || _userPaused || _pendingPhoto == null) return;
    final session = _sessionId, attempt = _attemptId;
    bool valid() =>
        mounted &&
        _foreground &&
        !_userPaused &&
        session == _sessionId &&
        attempt == _attemptId;
    final draft = ScanDraft(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      candidates: [],
      recognizedName: _pendingRecognizedName,
      language: 'en',
      date: DateTime.now(),
      identity: [],
      photo: _pendingPhoto,
      inferred: true,
    );
    setState(() => _busy = true);
    try {
      await widget.store.saveScanDraft(draft);
      if (!valid()) {
        await widget.store.removeScanDraft(draft.id);
        return;
      }
      _traceEvent('unresolved_kept', {
        'draft_id': draft.id,
        'engine_ready': false,
      });
      if (mounted)
        setState(() {
          _drafts.add(draft);
          _unresolvedCount++;
          _sessionPhotoBytes += draft.photo?.length ?? 0;
          _pendingPhoto = null;
          _gate.skip(_latestSample);
          _status = 'Foto guardada para revisão; ainda não identificada.';
        });
    } catch (_) {
      if (mounted) showError(context, 'Não foi possível guardar a foto.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _sameCopy() async {
    if (_copySaving ||
        _metadataSaving ||
        _unsavedResult ||
        _undoCopySaving ||
        _routePaused ||
        !_foreground ||
        _userPaused ||
        _drafts.isEmpty ||
        !_drafts.last.finishValid)
      return;
    // Pin the displayed saved card and invalidate the in-flight recognition.
    // Copy persistence has its own lock; it never clears the OCR busy state.
    final source = _drafts.last;
    final session = _sessionId, attempt = ++_attemptId;
    _pendingPhoto = null;
    bool valid() =>
        mounted &&
        _foreground &&
        !_userPaused &&
        session == _sessionId &&
        attempt == _attemptId;
    final clone = source.duplicate('${DateTime.now().microsecondsSinceEpoch}');
    _discardLiveResult();
    setState(() => _copySaving = true);
    try {
      await widget.store.saveScanDraft(clone);
      if (!valid()) {
        await widget.store.removeScanDraft(clone.id);
        return;
      }
      setState(() {
        _drafts.add(clone);
        _sessionPhotoBytes += clone.photo?.length ?? 0;
        _sessionCandidates += clone.candidates.length;
        _nextPrompt = true;
        _status = 'Cópia guardada. Próxima carta!';
      });
      _traceEvent('copy_kept', {
        'draft_id': clone.id,
        'source_draft_id': source.id,
        'print_id': clone.selected?.id,
        'engine_ready': clone.ready,
        'inferred': clone.inferred,
        'needs_print_check': clone.needsPrintCheck,
      });
      // Explicit copy feedback is independent of an OCR that is still finishing.
      _traceEvent('copy_feedback_requested', {'draft_id': clone.id});
      unawaited(ScanFeedback.accepted());
      if (!mounted) return;
      _copyNoticeTimer?.cancel();
      setState(() {
        _copyNotice = clone;
        _copyNoticeCount++;
      });
      _copyNoticeTimer = Timer(const Duration(seconds: 4), () {
        if (mounted && !_undoCopySaving) setState(_clearCopyNotice);
      });
    } catch (_) {
      if (mounted) showError(context, 'Não foi possível guardar a cópia.');
    } finally {
      if (mounted) setState(() => _copySaving = false);
    }
  }

  void _clearCopyNotice() {
    _copyNoticeTimer?.cancel();
    _copyNotice = null;
    _copyNoticeCount = 0;
  }

  Future<void> _undoCopy() async {
    final draft = _copyNotice;
    if (draft == null || _undoCopySaving) return;
    setState(() => _undoCopySaving = true);
    try {
      await widget.store.removeScanDraft(draft.id);
      _traceEvent('copy_undone', {'draft_id': draft.id});
      if (mounted)
        setState(() {
          _drafts.removeWhere((d) => d.id == draft.id);
          _measureSession();
          if (_copyNotice?.id == draft.id) _clearCopyNotice();
        });
    } catch (_) {
      if (mounted) showError(context, 'Não foi possível desfazer.');
    } finally {
      if (mounted) setState(() => _undoCopySaving = false);
    }
  }

  Future<void> _notifyReady() async {
    if (_feedbackPending &&
        mounted &&
        _foreground &&
        _monitoring &&
        !_userPaused) {
      _feedbackPending = false;
      final trace = _traceFeedback;
      _traceFeedback = null;
      setState(() => _nextPrompt = true);
      trace?.mark('feedback_requested');
      if (trace == null)
        _traceEvent('feedback_requested', {
          'draft_id': _drafts.isEmpty ? null : _drafts.last.id,
        });
      unawaited(
        ScanFeedback.accepted().then(
          (_) => trace?.mark('feedback_command_done'),
        ),
      );
      if (_guideEntry != null)
        debugPrint(
          'MTG_SCAN guide_estimate_to_feedback=${(_clock.elapsed - _guideEntry!).inMilliseconds}ms',
        );
      _guideEntry = null;
    }
  }

  Future<void> _resetSession() async {
    if (_copySaving || _recovering || _routePaused || _drafts.isEmpty) return;
    _setRoutePaused(true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Resetar sessão?'),
          content: Text(
            'Descartar as ${_drafts.length} leituras desta sessão? As cartas já salvas nas coleções serão mantidas.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Resetar sessão'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      ++_sessionId;
      ++_attemptId;
      _clearCopyNotice();
      _clearTraceWaiting('session_reset');
      _discardLiveResult();
      _pendingPhoto = null;
      _feedbackPending = false;
      setState(() => _busy = true);
      await _captureInFlight;
      await widget.store.resetScanSession();
      if (!mounted) return;
      _gate.restore(const []);
      _failedAttempts = 0;
      _latestSample = null;
      _quality.reset();
      _foilTracker.reset();
      _retryAfter = Duration.zero;
      _feedbackPending = false;
      setState(() {
        _drafts.clear();
        _pendingPhoto = null;
        _measureSession();
        _nextPrompt = false;
        _status = 'Sessão resetada. Posicione a primeira carta.';
      });
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Não foi possível resetar a sessão. Suas leituras foram mantidas.',
        );
    } finally {
      _setRoutePaused(false);
      if (mounted) {
        setState(() => _busy = false);
        if (_foreground) await _startMonitoring();
      }
    }
  }

  bool _current(int generation, int session, int attempt) =>
      mounted &&
      _foreground &&
      !_userPaused &&
      generation == _generation &&
      session == _sessionId &&
      attempt == _attemptId;

  void _pauseOrResume() {
    _traceEvent(_userPaused ? 'user_resume' : 'user_pause');
    _clearTraceWaiting('user_pause_or_resume');
    _discardLiveResult();
    if (_userPaused) {
      setState(() {
        _userPaused = false;
        _status = 'Retomado. Posicione a próxima carta.';
      });
    } else {
      ++_attemptId;
      _pendingPhoto = null;
      _feedbackPending = false;
      setState(() {
        _userPaused = true;
        _nextPrompt = false;
        _status = 'Pausado. Nenhuma leitura será guardada.';
      });
    }
    _syncAwake();
  }

  void _skipAttempt() {
    _traceEvent('user_skip');
    _clearTraceWaiting('user_skip');
    _discardLiveResult();
    ++_attemptId;
    _pendingPhoto = null;
    _feedbackPending = false;
    _foilTracker.reset();
    _gate.skip(_latestSample);
    setState(() {
      _nextPrompt = false;
      _status = 'Tentativa pulada. Retire ou troque a carta.';
    });
  }

  void _unresolved(String message) {
    _failedAttempts++;
    _retryAfter = _clock.elapsed + const Duration(seconds: 2);
    if (widget.quick && _failedAttempts >= 3) {
      _gate.skip(_latestSample);
      _status =
          '$message Troque a carta ou toque em Capturar para tentar de novo.';
    } else {
      _status = message;
    }
  }

  Future<void> _captureManually() {
    _gate.retry();
    _failedAttempts = 0;
    return _capture();
  }

  Future<void> _reviewSession({bool editLast = false}) async {
    if (_working || _routePaused) return;
    _setRoutePaused(true);
    final wasAutomatic = _automatic;
    setState(() => _automatic = false);
    try {
      if (!_draftsLoaded && _draftsFuture != null) {
        await _draftsFuture;
      }
      if (!mounted) return;
      final saved = await Navigator.push<int>(
        context,
        MaterialPageRoute(
          builder: (_) => SessionReviewScreen(
            store: widget.store,
            api: widget.api,
            drafts: _drafts,
            editDraftId: editLast && _drafts.isNotEmpty
                ? _drafts.last.id
                : null,
            targetDeckId: widget.targetDeckId,
            targetDeckName: widget.targetDeckName,
            targetDeckZone: widget.targetDeckZone,
          ),
        ),
      );
      final drafts = await widget.store.loadScanDrafts();
      if (!mounted) return;
      setState(() {
        _drafts = drafts;
        _measureSession();
        _status = saved == null
            ? 'Continue a sessão; suas leituras estão guardadas.'
            : '$saved cartas adicionadas à coleção.';
      });
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Não foi possível carregar a revisão. Tente novamente.',
        );
    } finally {
      _setRoutePaused(false);
      if (mounted) setState(() => _automatic = wasAutomatic);
      if (mounted && _foreground) await _startMonitoring();
    }
  }

  Future<void> _releaseCamera() async {
    _clearTraceWaiting('camera_release');
    _generation++;
    _attemptId++;
    _feedbackPending = false;
    _timer?.cancel();
    _monitoring = false;
    _quality.reset();
    _foilTracker.reset();
    final old = _camera;
    _camera = null;
    _latestFrame = null;
    if (old != null) await old.dispose();
  }

  Future<void> _openCamera() async {
    final generation = ++_generation;
    _focusing = false;
    _timer?.cancel();
    _monitoring = false;
    _quality.reset();
    _foilTracker.reset();
    final old = _camera;
    _camera = null;
    _latestFrame = null;
    if (old != null) await old.dispose();
    if (!mounted || !_foreground || generation != _generation) return;
    CameraController? controller;
    try {
      final cameras = await _loadCameras();
      if (cameras.isEmpty)
        throw StateError('Nenhuma câmera disponível. Use a busca manual.');
      controller = CameraController(
        _selectPrimaryRearCamera(cameras),
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      var minZoom = 1.0, maxZoom = 1.0;
      var zoomOptions = const <double>[];
      var activeZoom = 1.0;
      try {
        minZoom = await controller.getMinZoomLevel();
        maxZoom = await controller.getMaxZoomLevel();
        if (minZoom.isFinite && maxZoom.isFinite && maxZoom >= minZoom) {
          final options = [
            for (final preset in _zoomPresets)
              if (preset >= minZoom - 0.01 && preset <= maxZoom + 0.01) preset,
          ];
          if (options.length >= 2) {
            zoomOptions = options;
            activeZoom = options.contains(_zoom) ? _zoom : options.first;
            if (activeZoom != 1.0) {
              await controller.setZoomLevel(
                activeZoom.clamp(minZoom, maxZoom),
              );
            }
          }
        }
      } catch (_) {
        /* Zoom control is optional when unsupported. */
      }
      if (!mounted || !_foreground || generation != _generation) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _error = null;
        _torch = false;
        _minZoom = minZoom;
        _maxZoom = maxZoom;
        _zoomOptions = zoomOptions;
        _zoom = activeZoom;
      });
      await _startMonitoring();
      if (!mounted || !_foreground || generation != _generation) return;
      unawaited(_setInitialFocusMode(controller, generation));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusGuide();
      });
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!_working &&
            !_userPaused &&
            !_routePaused &&
            _foreground &&
            !_recovering &&
            _clock.elapsed - _lastSample > const Duration(seconds: 4) &&
            _streamRecoveries < 2) {
          _recoverStream();
          return;
        }
        if (!_working &&
            _monitoring &&
            !_quality.fresh(_clock.elapsed) &&
            _quality.state.ready) {
          _quality.reset();
          if (mounted) setState(() {});
        }
        if (!_working &&
            !_userPaused &&
            !_routePaused &&
            _automatic &&
            _clock.elapsed >= _retryAfter &&
            _sessionReady &&
            (!_useMemory || _hadCard) &&
            (!widget.quick ||
                _gate.shouldRead(_latestSample, _clock.elapsed)) &&
            _monitoring &&
            _quality.state.ready &&
            _quality.fresh(_clock.elapsed)) {
          _traceNextCapture?.mark('next_capture_eligible');
          _traceNextCapture = null;
          _capture(automatic: true);
        }
      });
    } catch (error) {
      _resetCameraCache();
      await controller?.dispose();
      if (mounted && _foreground && generation == _generation) {
        setState(
          () =>
              _error = error is CameraException && error.code.contains('Access')
              ? 'Permita o acesso à câmera nas configurações do Android ou use a busca manual.'
              : 'Não foi possível abrir a câmera: $error',
        );
      }
    }
  }

  Future<void> _recoverStream() async {
    _recovering = true;
    _streamRecoveries++;
    if (mounted) setState(() => _status = 'Retomando a câmera…');
    try {
      await _openCamera();
      await _notifyReady();
    } finally {
      _recovering = false;
    }
  }

  Future<void> _startMonitoring({ScanAttemptTrace? trace}) async {
    final camera = _camera;
    final generation = _generation;
    if (camera == null ||
        !camera.value.isInitialized ||
        !_foreground ||
        _routePaused)
      return;
    if (!_useMemory || !camera.value.isStreamingImages) {
      _quality.reset();
      _lastSample = _clock.elapsed;
    }
    trace?.mark('stream_resume_start');
    try {
      if (!camera.value.isStreamingImages) {
        await camera.startImageStream((image) {
          if (!mounted ||
              (_busy && !_useMemory) ||
              _userPaused ||
              _routePaused ||
              !_foreground ||
              generation != _generation)
            return;
          final now = _clock.elapsed;
          if (now - _lastSample < const Duration(milliseconds: 100)) return;
          _lastSample = now;
          final viewport = _viewport;
          final guide = _guide;
          if (viewport == null || guide == null || image.planes.isEmpty) return;
          try {
            final plane = image.planes.first;
            final rotation = image.width > image.height
                ? camera.description.sensorOrientation
                : 0;
            final sample = sampleGuideLuminance(
              bytes: plane.bytes,
              imageWidth: image.width,
              imageHeight: image.height,
              bytesPerRow: plane.bytesPerRow,
              bytesPerPixel: plane.bytesPerPixel ?? 1,
              rotation: rotation,
              viewportWidth: viewport.width,
              viewportHeight: viewport.height,
              left: guide.left,
              top: guide.top,
              width: guide.width,
              height: guide.height,
            );
            final hasCard = sample.contrast >= 10 || sample.detail >= 5;
            if (hasCard && !_hadCard) _guideEntry = now;
            if (!hasCard) _guideEntry = null;
            _hadCard = hasCard;
            _streamRecoveries = 0;
            _latestSample = sample;
            if (_useMemory) _latestFrame = CameraFrame(image, rotation, now);
            if (!hasCard) {
              _foilTracker.reset();
            } else if (image.planes.length >= 3) {
              final hsvFrame = ArtBoxHsvFrame.fromYuv420(
                imageWidth: image.width,
                imageHeight: image.height,
                rotation: rotation,
                viewport: viewport,
                guide: guide,
                yBytes: image.planes[0].bytes,
                yRowStride: image.planes[0].bytesPerRow,
                yPixelStride: image.planes[0].bytesPerPixel ?? 1,
                uBytes: image.planes[1].bytes,
                uRowStride: image.planes[1].bytesPerRow,
                uPixelStride: image.planes[1].bytesPerPixel ?? 1,
                vBytes: image.planes[2].bytes,
                vRowStride: image.planes[2].bytesPerRow,
                vPixelStride: image.planes[2].bytesPerPixel ?? 1,
                landscapeGuide: _landscapeGuide,
              );
              if (hsvFrame != null) _foilTracker.addFrame(hsvFrame);
            }

            if (widget.quick) {
              final wasWaiting = _gate.waitingForChange;
              final wasChanged = _gate.changedCard;
              _gate.observe(sample, now);
              if (ScanTelemetry.enabled &&
                  now - _lastGateTrace >= const Duration(seconds: 1)) {
                _gate.shouldRead(sample, now);
                if (_lastGateReason != _gate.waitReason) {
                  _lastGateReason = _gate.waitReason;
                  _lastGateTrace = now;
                  _traceEvent('gate_state', {
                    'reason': _gate.waitReason,
                    'structure_delta': _gate.structureDelta,
                    'changed': _gate.changedCard,
                  });
                }
              }

              if (wasWaiting && !_gate.waitingForChange) _failedAttempts = 0;
              if (ScanTelemetry.enabled &&
                  hasCard &&
                  !wasChanged &&
                  _gate.changedCard) {
                _traceGuideEstimate = now;
                _traceEntryKind = _gate.structureDelta > 18
                    ? 'changed_structure_heuristic'
                    : 'changed_luminance_heuristic';
                _traceEvent('guide_entry_estimate', {'kind': _traceEntryKind});
              }
            }
            if (ScanTelemetry.enabled) {
              if (hasCard && !_traceHadCard) {
                _traceGuideEstimate = now;
                _traceEntryKind = 'luminance_presence_heuristic';
                _traceEvent('guide_entry_estimate', {'kind': _traceEntryKind});
              }
              if (!hasCard) {
                _traceGuideEstimate = null;
                _traceEntryKind = null;
              }
              _traceHadCard = hasCard;
              _traceStreamSample?.mark('stream_first_sample', {
                'has_card_heuristic': hasCard,
              });
              _traceStreamSample = null;
            }
            if (ScanTelemetry.enabled &&
                now - _lastQualityTrace >= const Duration(seconds: 1)) {
              _lastQualityTrace = now;
              final interior = sample.focusInterior;
              _traceEvent('frame_quality', {
                'detail': interior.detail,
                'contrast': interior.contrast,
                'brightness': interior.brightness,
                'focus_policy': 'initial_and_manual_only',
                'gate_reason': _gate.waitReason,
              });
            }
            final old = _quality.state;
            final state = _quality.observe(sample, now);
            if (old.signal != state.signal ||
                old.message != state.message ||
                !_monitoring) {
              setState(() {
                _monitoring = true;
                _qualityError = null;
              });
            }
          } catch (_) {
            _quality.reset();
            setState(() {
              _monitoring = false;
              if (!widget.quick) _automatic = false;
              _qualityError =
                  'Não foi possível avaliar a imagem. Centralize, toque para focar e capture manualmente.';
            });
          }
        });
      }
      if (mounted && generation == _generation)
        setState(() {
          _monitoring = true;
          _qualityError = null;
        });
      if (mounted && generation == _generation) {
        trace?.mark('stream_resume_ack');
        if (trace != null) _traceStreamSample = trace;
      }
    } catch (error) {
      trace?.mark('stream_resume_failed');
      debugPrint('Monitor de imagem: $error');
      if (mounted && generation == _generation)
        setState(() {
          _monitoring = false;
          if (!widget.quick) _automatic = false;
          _qualityError =
              'Estabilidade indisponível. Centralize, toque para focar e capture manualmente.';
        });
    }
  }

  Future<void> _focusGuide() async {
    final camera = _camera;
    final viewport = _viewport;
    final guide = _guide;
    final generation = _generation;
    if (camera == null ||
        viewport == null ||
        guide == null ||
        !mounted ||
        !_foreground ||
        _routePaused ||
        _userPaused ||
        _focusing)
      return;
    if (_busy || !camera.value.isStreamingImages) {
      _focusRequested = true;
      if (mounted)
        setState(() => _status = 'Foco solicitado; ajustando após a foto.');
      return;
    }
    _focusing = true;
    _quality.reset();
    _traceEvent('focus_request', {'policy': 'initial_and_manual_only'});
    if (mounted) setState(() {});
    bool current() =>
        mounted &&
        _foreground &&
        !_routePaused &&
        !_userPaused &&
        generation == _generation &&
        identical(camera, _camera);
    final point = Offset(
      (guide.center.dx / viewport.width).clamp(0.0, 1.0),
      (guide.center.dy / viewport.height).clamp(0.0, 1.0),
    );
    try {
      await camera.setFocusMode(FocusMode.auto);
      if (!current()) return;
      await camera.setFocusPoint(point);
      if (!current()) return;
      await camera.setExposurePoint(point);
      if (current())
        _traceEvent('focus_command_done', {
          'policy': 'initial_and_manual_only',
        });
    } catch (error) {
      if (current())
        _traceEvent('focus_command_failed', {
          'type': error.runtimeType.toString(),
        });
      debugPrint('Foco automático: $error');
    } finally {
      if (generation == _generation && identical(camera, _camera)) {
        _focusing = false;
        _quality.reset();
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _setInitialFocusMode(
    CameraController controller,
    int generation,
  ) async {
    if (!mounted ||
        !_foreground ||
        generation != _generation ||
        !identical(controller, _camera)) {
      return;
    }
    try {
      await controller.setFocusMode(FocusMode.auto);
    } catch (error) {
      if (mounted && generation == _generation && identical(controller, _camera)) {
        debugPrint('Modo de foco inicial: $error');
      }
    }
  }

  Future<void> _cycleZoom() async {
    final camera = _camera;
    if (camera == null ||
        !camera.value.isInitialized ||
        _working ||
        _zoomOptions.length < 2) {
      return;
    }
    final currentIndex = _zoomOptions.indexOf(_zoom);
    final next = _zoomOptions[(currentIndex + 1) % _zoomOptions.length];
    try {
      await camera.setZoomLevel(next.clamp(_minZoom, _maxZoom));
      if (!mounted || !identical(camera, _camera)) return;
      _quality.reset();
      _foilTracker.reset();
      _latestFrame = null;
      _latestSample = null;
      setState(() => _zoom = next);
      _traceEvent('zoom_changed', {'zoom': next});
    } catch (error) {
      debugPrint('Zoom indisponível: $error');
    }
  }

  Color get _signalColor => switch (_quality.state.signal) {
    CaptureSignal.red => const Color(0xFFFF6B6B),
    CaptureSignal.yellow => const Color(0xFFFFC857),
    CaptureSignal.green => const Color(0xFFB6F36B),
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _syncAwake();
    if (_foreground) {
      _openCamera();
    } else {
      _releaseCamera();
    }
  }

  @override
  void dispose() {
    unawaited(ScreenAwake.setEnabled(false));
    WidgetsBinding.instance.removeObserver(this);
    _sessionId++;
    _attemptId++;
    _clearCopyNotice();
    _releaseCamera();
    unawaited(
      _ocr.close().catchError((Object error) {
        debugPrint('Falha ao encerrar OCR: $error');
      }),
    );
    _actionNoticeTimer?.cancel();
    super.dispose();
  }

  Future<void> _capture({bool automatic = false}) async {
    if (_working) return;
    final running = _runCapture(automatic: automatic);
    _captureInFlight = running;
    try {
      await running;
    } finally {
      if (identical(_captureInFlight, running)) _captureInFlight = null;
    }
  }

  Future<void> _runCapture({bool automatic = false}) async {
    final camera = _camera;
    final viewport = _viewport;
    final guide = _guide;
    if (_working ||
        _focusing ||
        _userPaused ||
        _routePaused ||
        !_foreground ||
        camera == null ||
        !camera.value.isInitialized ||
        viewport == null ||
        guide == null)
      return;
    if (automatic &&
        (!_monitoring ||
            !_quality.state.ready ||
            !_quality.fresh(_clock.elapsed)))
      return;
    final generation = _generation;
    final session = _sessionId;
    final attempt = ++_attemptId;
    if (!automatic) {
      _traceNextCapture?.mark('next_capture_manual');
      _traceNextCapture = null;
    }
    final scanClock =
        _clock; // A completed API zone must not retain this screen.
    final performance = ScanPerformance(
      startUs: scanClock.elapsedMicroseconds,
      nowUs: () => scanClock.elapsedMicroseconds,
    );
    _resultAttempt = attempt;
    final trace = ScanAttemptTrace(
      session: _traceSession,
      cycle: session,
      attempt: attempt,
      profile: _profile.name,
      captureMode: _quality.mode.name,
      startUs: performance.startUs,
      nowUs: () => scanClock.elapsedMicroseconds,
      entryEstimateUs: _traceGuideEstimate?.inMicroseconds,
      entryKind: _traceEntryKind,
      sink: (row) {
        performance.event(row);
        if (ScanTelemetry.enabled) ScanTelemetry.output(row);
      },
    );
    trace.mark('capture_start', {
      'policy': 'initial_and_manual_only',
      'ocr_language': _ocrLanguage.name,
    });
    bool current() => _current(generation, session, attempt);
    final timing = Stopwatch()..start();
    var previousMs = 0;
    int? rss;
    if (attempt % 10 == 0) {
      try {
        rss = ProcessInfo.currentRss;
      } catch (_) {}
    }
    void mark(String phase) {
      final total = timing.elapsedMilliseconds;
      debugPrint(
        'MTG_SCAN session=$session attempt=$attempt $phase=${total - previousMs}ms total=${total}ms drafts=${_drafts.length} session_photo_bytes=$_sessionPhotoBytes session_candidates=$_sessionCandidates rss_bytes=${rss ?? "unavailable"} ${OfficialImages.cache.diagnostics}',
      );
      previousMs = total;
    }

    final opticalFoilScore = _foilTracker.computeSpecularityScore();
    final frame = _latestFrame;
    final memory =
        automatic &&
        _useMemory &&
        !_photoFallback &&
        frame != null &&
        frame.usable &&
        _clock.elapsed - frame.at <= const Duration(milliseconds: 400);
    _photoFallback = false;
    var usedMemory = false;
    var localVisual = <CardPrint>[];
    setState(() {
      _busy = true;
      _clearLiveResult();
      if (!memory) _monitoring = false;
      _nextPrompt = false;
      _status = 'Capturando imagem…';
    });
    _pendingPhoto = null;
    _pendingRecognizedName = null;
    File? original;
    OcrReading? decisionReading;
    Recognition? decisionResult;
    var decisionOutcome = 'cancelled';
    String? decisionDraftId;
    if (widget.quick) _gate.probed(_clock.elapsed);
    try {
      if (!_draftsLoaded && _draftsFuture != null) {
        try {
          await _draftsFuture;
        } catch (_) {
          return;
        }
        if (!current()) return;
      }
      Future<OcrReading> readPhoto() async {
        if (camera.value.isStreamingImages) {
          trace.mark('stream_stop_start');
          await camera.stopImageStream().timeout(const Duration(seconds: 8));
          _monitoring = false;
          trace.mark('stream_stop_done');
        }
        if (!current()) throw const ResolutionSuperseded();
        trace.mark('photo_start');
        final capture = await camera.takePicture().timeout(
          const Duration(seconds: 8),
        );
        trace.mark('photo_done');
        original = File(capture.path);
        if (!current()) throw const ResolutionSuperseded();
        trace.mark('photo_read_start');
        final bytes = await original!.readAsBytes();
        trace.mark('photo_read_done', {'bytes': bytes.length});
        trace.mark('ocr_start', {'capture_source': 'photo'});
        return _ocr
            .read({
              'bytes': bytes,
              'viewportWidth': viewport.width,
              'viewportHeight': viewport.height,
              'left': guide.left,
              'top': guide.top,
              'width': guide.width,
              'height': guide.height,
              'enhanceFooter': _profile.enhanceFooter,
              'ocrLanguage': _ocrLanguage,
              'sidewaysTitle': _landscapeGuide,
              'selectiveFooter': true,
              'singlePrintForName': (String name) =>
                  _catalogEnabled && _catalog.identity(name).length == 1,
              if (_printedNames != null)
                'selectName': _printedNames!.selectTitle,
              'maxOcrWidth': _profile.maxOcrWidth,
              'trace': trace,
              'deadlineUtcMs': DateTime.now()
                  .add(const Duration(seconds: 10))
                  .millisecondsSinceEpoch,
            })
            .timeout(const Duration(seconds: 10));
      }

      OcrReading reading;
      if (memory) {
        try {
          trace.mark('ocr_start', {'capture_source': 'stream'});
          reading = await _ocr
              .read(
                frame.input({
                  'viewportWidth': viewport.width,
                  'viewportHeight': viewport.height,
                  'left': guide.left,
                  'top': guide.top,
                  'width': guide.width,
                  'height': guide.height,
                  'enhanceFooter': _profile.enhanceFooter,
                  'ocrLanguage': _ocrLanguage,
                  'sidewaysTitle': _landscapeGuide,
                  'selectiveFooter': true,
                  'singlePrintForName': (String name) =>
                      _catalogEnabled && _catalog.identity(name).length == 1,
                  if (_printedNames != null)
                    'selectName': _printedNames!.selectTitle,
                  'maxOcrWidth': _profile.maxOcrWidth,
                  'trace': trace,
                  'deadlineUtcMs': DateTime.now()
                      .add(const Duration(seconds: 10))
                      .millisecondsSinceEpoch,
                  'onPrepared': (FrameSample quality, Uint8List thumb) async {
                    if (!current()) throw const ResolutionSuperseded();
                    trace.mark('local_visual_start', {
                      'catalog_version': _catalog.version,
                    });
                    final match = _catalogEnabled
                        ? _catalog.match(quality)
                        : const CatalogVisualMatch([], 255);
                    localVisual = match.cards;
                    trace.mark('local_visual_done', {
                      'count': localVisual.length,
                      'distance': match.distance,
                    });
                    final oracles = localVisual.map((c) => c.oracleId).toSet();
                    final names = {
                      ..._catalog.namesFor(localVisual),
                      ...?_printedNames?.titlesFor(oracles),
                    }.toList();
                    final all = oracles.length == 1
                        ? _catalog.printsForOracle(oracles.single)
                        : <CardPrint>[];
                    return MemoryReadPlan(
                      titleNames: names,
                      singleVerifiedPrint:
                          all.length == 1 &&
                          _catalog.hasVerifiedCompleteOracle(
                            all.single.oracleId,
                          ),
                    );
                  },
                }),
              )
              .timeout(const Duration(seconds: 10));
          usedMemory = true;
          if (reading.text.trim().isEmpty) {
            trace.mark('memory_photo_fallback', {'reason': 'empty_text'});
            usedMemory = false;
            reading = await readPhoto();
          }
        } on ResolutionSuperseded {
          rethrow;
        } catch (error) {
          if (!current()) return;
          trace.mark('memory_photo_fallback', {
            'reason': error.runtimeType.toString(),
          });
          _memoryFaulted = true;
          usedMemory = false;
          reading = await readPhoto();
        }
      } else {
        reading = await readPhoto();
      }
      mark('ocr');
      trace.mark('ocr_done');
      if (!current()) return;
      reading = _printedNames?.englishReading(reading) ?? reading;
      decisionReading = reading;
      decisionOutcome = reading.text.trim().isEmpty ? 'empty_ocr' : 'read';
      _pendingPhoto =
          reading.thumbnail ??
          (reading.photo == null
              ? null
              : await compute(sessionThumbnail, reading.photo!));
      if (!current()) {
        _pendingPhoto = null;
        return;
      }
      if (automatic &&
          _quality.mode == CaptureMode.precision &&
          reading.quality?.problem != null) {
        decisionOutcome = 'quality_rejected';
        trace.outcome = 'quality_rejected';
        setState(() => _status = reading.quality!.problem!);
        return;
      }
      if (reading.text.trim().isEmpty) {
        trace.outcome = 'empty_ocr';
        if (widget.quick) {
          setState(() => _unresolved('Aguardando carta legível…'));
        } else {
          setState(() => _automatic = false);
          if (!mounted) return;
          showError(
            context,
            'Texto não encontrado. Ajuste foco, iluminação e posição.',
          );
        }
        return;
      }
      final evidence = CardEvidence.fromReading(reading, assumeEnglish: true);
      _pendingRecognizedName = evidence.name;
      if (evidence.name != null)
        trace.mark('name_hint', {
          'name': evidence.name!.substring(
            0,
            math.min(256, evidence.name!.length),
          ),
          'validated': false,
        });
      final lastPrint = _drafts.isEmpty ? null : _drafts.last.selected;
      if (widget.quick &&
          lastPrint != null &&
          !_gate.changedCard &&
          evidence.setCode == lastPrint.setCode &&
          evidence.number == canonicalNumber(lastPrint.collectorNumber) &&
          evidence.name != null &&
          canonicalName(evidence.name!) == canonicalName(lastPrint.name)) {
        decisionOutcome = 'duplicate_rejected';
        trace.outcome = 'duplicate_rejected';
        setState(
          () => _status =
              'Já lida. Troque a carta; para uma cópia igual, toque em +1 cópia igual.',
        );
        return;
      }
      final knownIdentity = evidence.name == null
          ? null
          : _printedNames?.lookup(evidence.name!);
      if (knownIdentity != null) {
        setState(() {
          _liveIdentity = knownIdentity.englishName;
          _livePrintedTitle = _printedNames?.printedTitleFor(
            reading,
            knownIdentity.englishName,
          );
          _livePhoto = _pendingPhoto;
        });
        performance.point('first_result');
        _resultFrame(performance, attempt);
      }
      setState(() => _status = 'Buscando a impressão…');
      final resolutionTiming = Stopwatch()..start();
      trace.mark('visual_start');
      if (localVisual.isEmpty && _catalogEnabled && reading.quality != null)
        localVisual = _catalog.match(reading.quality!).cards;
      final legacyCandidates =
          _visualExperiment && _visual.ready && reading.photo != null
          ? await _visual.shortlist(reading.photo!)
          : <CardPrint>[];
      if (!current()) return;
      trace.mark('visual_done');
      trace.mark('lookup_start');
      var recognition = await performance.observe(
        () => PrintResolver(widget.api, printedNames: _printedNames)
            .resolve(
              reading,
              deferVisualComparison: widget.quick,
              stillCurrent: () =>
                  current() && resolutionTiming.elapsed < _profile.deadline,
              profile: _profile,
              library: _library,
              catalog: _catalogEnabled ? _catalog : null,
              visualCandidates: [...localVisual, ...legacyCandidates],
            )
            .timeout(_profile.deadline),
      );
      recognition = preferBatchSet(recognition, evidence, _batchSet);
      decisionResult = recognition;
      decisionOutcome = recognition.candidates.isEmpty
          ? 'not_found'
          : 'resolved';
      mark('scryfall');
      trace.mark('candidates_ready', {
        'count': recognition.candidates.length,
        'suggested_print_id': recognition.suggestedPrint?.id,
        'exact_evidence': recognition.exactEvidence,
        'unique_print_verified': recognition.uniquePrintVerified,
        'standard_assumed': recognition.standardAssumed,
        'catalog_version': _catalogEnabled ? _catalog.version : null,
        'capture_source': usedMemory ? 'stream' : 'photo',
        'evidence_set': evidence.setCode,
        'evidence_number': evidence.number,
        'evidence_conflicting': evidence.conflicting,
        'evidence_number_corrected': evidence.numberCorrected,
        'stale': recognition.stale,
        'needs_print_check': recognition.deferredPrintCheck,
        'require_review': recognition.requireReview,
      });
      if (!mounted || !current()) return;
      if (widget.quick) {
        if (recognition.candidates.isEmpty) {
          trace.outcome = 'not_found';
          if (usedMemory) _photoFallback = true;
          setState(
            () => _unresolved(
              'Carta não identificada. Guarde a foto para revisão ou tente novamente.',
            ),
          );
          return;
        }
        mark('decision');
        setState(() => _status = 'Guardando leitura para revisão…');
        final staged = await _stage(
          recognition,
          reading: reading,
          evidence: evidence,
          opticalFoilScore: opticalFoilScore,
          stillCurrent: current,
          trace: trace,
          performance: performance,
        );
        decisionDraftId = staged?.id;
        decisionOutcome = staged != null
            ? 'draft_kept'
            : current()
            ? 'duplicate_or_discarded'
            : 'cancelled';
        if (current()) _failedAttempts = 0;
        mark('draft');
        return;
      }
      _setRoutePaused(true);
      _foilTracker.reset();
      if (!mounted) return;
      final saved = await Navigator.push<CollectionCard>(
        context,
        MaterialPageRoute(
          builder: (_) {
            if (recognition.candidates.length == 1) {
              final candidate = recognition.candidates.single;
              final foilRes = resolveCardFinish(
                availableFinishes: candidate.card.finishes,
                footerIndicatesFoil: evidence.footerIndicatesFoil,
                opticalSpecularityScore: opticalFoilScore,
              );
              final notes = [
                candidate.reason,
                foilRes.reason,
                if ((recognition.warning ?? '').isNotEmpty)
                  recognition.warning!,
              ].join('\n');
              return ConfirmationScreen(
                card: candidate.card,
                store: widget.store,
                stale: recognition.stale,
                confidence: candidate.confidence,
                initialFinish: foilRes.finish,
                recognitionNote: notes,
                incorrectBuilder: (_) =>
                    SearchScreen(store: widget.store, api: widget.api),
              );
            }
            return RecognitionScreen(
              recognition: recognition,
              store: widget.store,
              api: widget.api,
              footerIndicatesFoil: evidence.footerIndicatesFoil,
              opticalSpecularityScore: opticalFoilScore,
            );
          },
        ),
      );
      trace.outcome = saved == null
          ? 'manual_review_cancelled'
          : 'manual_saved';
      if (mounted && saved != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Carta adicionada à coleção.')),
        );
      }
      if (mounted && !widget.quick) setState(() => _automatic = false);
    } catch (error) {
      if (current()) {
        decisionOutcome = 'error';
        trace.outcome = 'error';
        trace.mark('error', {'type': error.runtimeType.toString()});
      }
      if (current()) {
        // A failed native OCR may not return its crop. Retain only a reduced
        // captured photo on this error path, before temporary-file cleanup.
        final photoFile = original;
        if (widget.quick && _pendingPhoto == null && photoFile != null) {
          try {
            final bytes = await photoFile.readAsBytes();
            if (bytes.length >= 16)
              _pendingPhoto = await compute(sessionThumbnail, bytes);
          } catch (_) {
            /* A failed capture can have no readable photo. */
          }
          if (!current()) {
            _pendingPhoto = null;
            return;
          }
        }
        setState(() {
          if (!widget.quick) _automatic = false;
          _unresolved('Leitura não salva. Tentando novamente…');
        });
        debugPrint('Falha na leitura: $error');
        if (!widget.quick && mounted)
          showError(
            context,
            'Não foi possível ler a carta. Ajuste foco e iluminação e tente novamente.',
          );
      }
    } finally {
      try {
        final photoFile = original;
        if (photoFile != null && await photoFile.exists())
          await photoFile.delete();
      } catch (_) {
        // Limpeza de arquivo temporário não impede liberar os controles.
      }
      if (mounted && attempt == _attemptId) {
        setState(_clearLiveResult);
        if (decisionDraftId == null) _resultAttempt = null;
      }
      if (!widget.quick) _setRoutePaused(false);
      if (mounted && _foreground && generation == _generation) {
        await _startMonitoring(trace: trace);
        if (current()) _traceNextCapture = trace;
      }
      if (mounted && session == _sessionId) setState(() => _busy = false);
      performance.point('capture_ready');
      if (mounted && _foreground && generation == _generation) {
        if (_focusRequested) {
          _focusRequested = false;
          await _focusGuide();
        }
        unawaited(_notifyReady());
      }
      final journalOutcome = decisionDraftId != null
          ? 'draft_kept'
          : !current()
          ? 'cancelled_or_superseded'
          : trace.outcome == 'in_progress'
          ? decisionOutcome
          : trace.outcome;
      final attemptElapsedMs = timing.elapsedMilliseconds;
      final performanceReady = () async {
        if (mounted && widget.quick) {
          try {
            await WidgetsBinding.instance.endOfFrame.timeout(
              const Duration(milliseconds: 250),
            );
          } catch (_) {}
        }
        return performance.snapshot();
      }();
      unawaited(
        ScanDecisionJournal(widget.store).append(
          session: _traceSession,
          attempt: attempt,
          profile: _profile.name,
          outcome: journalOutcome,
          reading: decisionReading,
          result: decisionResult,
          elapsedMs: attemptElapsedMs,
          performanceReady: performanceReady,
          draftId: decisionDraftId,
          preferredSet: _batchSet,
          ocrLanguage: _ocrLanguage.name,
        ),
      );
      mark('finished');
      {
        if (!trace.kept && !current())
          trace.outcome = 'cancelled_or_superseded';
        trace.finish();
      }
    }
  }

  Future<void> _manual() async {
    if (_working) return;
    _setRoutePaused(true);
    final wasAutomatic = _automatic;
    setState(() => _automatic = false);
    try {
      if (widget.quick) {
        final selected = await Navigator.push<CardPrint>(
          context,
          MaterialPageRoute(
            builder: (_) => SearchScreen(
              store: widget.store,
              api: widget.api,
              selectOnly: true,
            ),
          ),
        );
        if (selected != null && mounted)
          await _stage(
            Recognition([PrintCandidate(selected, 1, 'Escolha manual')]),
            manual: true,
          );
      } else {
        await Navigator.push<CollectionCard>(
          context,
          MaterialPageRoute(
            builder: (_) => SearchScreen(store: widget.store, api: widget.api),
          ),
        );
      }
    } catch (_) {
      if (mounted)
        showError(
          context,
          'Não foi possível guardar a leitura. Tente novamente.',
        );
    } finally {
      _setRoutePaused(false);
      if (mounted) setState(() => _automatic = wasAutomatic);
      if (mounted && _foreground) {
        await _startMonitoring();
        await _notifyReady();
      }
    }
  }

  Future<void> _changeProfile(ScanProfile profile) async {
    _profileEdited = true;
    setState(() => _profile = profile);
    try {
      await widget.store.writeCache(
        'mtg-local:scanner:profile',
        CacheEntry(profile.name, DateTime.utc(2100)),
      );
    } catch (_) {
      /* Mode still applies to this session. */
    }
  }

  Future<void> _pickProfile() async {
    if (_working) return;
    _setRoutePaused(true);
    try {
      final picked = await showModalBottomSheet<ScanProfile>(
        context: context,
        builder: (c) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final profile in ScanProfile.values)
                ListTile(
                  title: Text(profile.label),
                  leading: Icon(
                    _profile == profile
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                  ),
                  subtitle: Text(switch (profile) {
                    ScanProfile.fast =>
                      'Uma leitura inicial; dúvidas ficam para revisão.',
                    ScanProfile.balanced =>
                      'Rodapé seletivo; reimpressões conferidas na revisão.',
                    ScanProfile.rigorous =>
                      'Verificações adicionais antes de liberar a próxima carta.',
                  }),
                  onTap: () => Navigator.pop(c, profile),
                ),
            ],
          ),
        ),
      );
      if (picked != null && mounted) await _changeProfile(picked);
    } finally {
      _setRoutePaused(false);
    }
  }

  Future<void> _prepareVisual() async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Preparar experimento visual?'),
        content: const Text(
          'Até 200 imagens de referência das primeiras três edições locais, limite de 20 MB. É um piloto opcional; similaridade de arte não confirma edição nem acabamento.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Preparar referências'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    var cancelled = false, text = 'Preparando referências…', done = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => StatefulBuilder(
        builder: (_, refresh) {
          if (!done) {
            done = true;
            Future<void>(() async {
              try {
                await _visual.prepare(
                  _library,
                  current: () => mounted && c.mounted && !cancelled,
                  progress: (n, total, bytes) {
                    if (c.mounted)
                      refresh(
                        () => text =
                            '$n/$total imagens · ${(bytes / 1024 / 1024).toStringAsFixed(2)} MB',
                      );
                  },
                );
                if (c.mounted) Navigator.pop(c);
              } catch (e) {
                if (c.mounted) {
                  refresh(() => text = e.toString());
                }
              }
            });
          }
          return AlertDialog(
            title: const Text('Experimento visual'),
            content: Text(text),
            actions: [
              TextButton(
                onPressed: () {
                  cancelled = true;
                  Navigator.pop(c);
                },
                child: const Text('Cancelar / fechar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _settings() async {
    if (_copySaving) return;
    _setRoutePaused(true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (_, updateSheet) {
            void update(VoidCallback change) {
              setState(change);
              updateSheet(() {});
            }

            return SafeArea(
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Ajustes do scanner',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      SwitchListTile(
                        title: const Text('Leitura contínua da câmera'),
                        subtitle: const Text(
                          'Usa a imagem ao vivo. Desative para comparar com a captura por foto.',
                        ),
                        value: _memoryFrames && !_memoryFaulted,
                        onChanged: (v) => update(() {
                          _memoryFrames = v;
                          _memoryFaulted = false;
                        }),
                      ),
                      SwitchListTile(
                        title: const Text('Reconhecimento local'),
                        subtitle: Text(
                          _catalog.ready
                              ? '${_catalog.identityCount} cartas · ${_catalog.cards.length} impressões · ${_catalog.fresh ? 'base recente' : 'atualização recomendada'}'
                              : 'Base indisponível; busca online continua disponível',
                        ),
                        value: _catalogEnabled,
                        onChanged: (v) => update(() => _catalogEnabled = v),
                      ),
                      TextButton(
                        onPressed: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => CatalogScreen(
                                catalog: _catalog,
                                api: widget.api,
                                distribution: _distribution,
                              ),
                            ),
                          );
                          if (mounted) updateSheet(() {});
                        },
                        child: const Text('Catálogo e pacotes de referência'),
                      ),
                      SwitchListTile(
                        title: const Text('Piloto visual anterior'),
                        subtitle: Text(
                          _visual.ready
                              ? '${_visual.signatures.length} referências; OCR decide a impressão'
                              : 'Prepare referências primeiro; OCR permanece disponível',
                        ),
                        value: _visualExperiment,
                        onChanged: _visual.ready
                            ? (v) => update(() => _visualExperiment = v)
                            : null,
                      ),
                      TextButton(
                        onPressed: () async {
                          await _prepareVisual();
                          if (mounted) updateSheet(() {});
                        },
                        child: const Text('Preparar referências visuais'),
                      ),
                      TextFormField(
                        initialValue: _batchSet ?? '',
                        maxLength: 6,
                        decoration: const InputDecoration(
                          labelText: 'Lote da mesma edição (opcional)',
                          hintText: 'Ex.: DSK · vazio para lote misto',
                          helperText:
                              'Preferência temporária para a básica; não confirma edição.',
                        ),
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                            RegExp('[a-zA-Z0-9]'),
                          ),
                        ],
                        onChanged: (v) => update(
                          () => _batchSet = v.trim().isEmpty
                              ? null
                              : v.trim().toLowerCase(),
                        ),
                      ),
                      DropdownButtonFormField<OcrLanguage>(
                        initialValue: _ocrLanguage,
                        decoration: const InputDecoration(
                          labelText: 'Idioma da leitura',
                        ),
                        items: OcrLanguage.values
                            .map(
                              (v) => DropdownMenuItem(
                                value: v,
                                child: Text(v.label),
                              ),
                            )
                            .toList(),
                        onChanged: (value) async {
                          if (value == null) return;
                          _ocrLanguageEdited = true;
                          update(() => _ocrLanguage = value);
                          try {
                            await widget.store.writeCache(
                              'mtg-local:scanner:ocr-language',
                              CacheEntry(value.name, DateTime.utc(2100)),
                            );
                          } catch (_) {
                            /* The selected script still applies to this screen. */
                          }
                        },
                      ),
                      const Text('Modo de leitura'),
                      DropdownButton<ScanProfile>(
                        value: _profile,
                        items: ScanProfile.values
                            .map(
                              (p) => DropdownMenuItem(
                                value: p,
                                child: Text(p.label),
                              ),
                            )
                            .toList(),
                        onChanged: (p) async {
                          await _changeProfile(p!);
                          if (mounted) updateSheet(() {});
                        },
                      ),
                      const Text(
                        'Rápido encaminha dúvidas à revisão. Equilibrado aprofunda dados ausentes. Rigoroso exige evidência mais consistente. Nenhum modo espera um tempo programado.',
                      ),
                      ListTile(
                        title: const Text('Edições e dados locais'),
                        subtitle: Text(
                          _library.selected.isEmpty
                              ? 'Busca geral'
                              : _library.selected.join(', ').toUpperCase(),
                        ),
                        trailing: const Icon(Icons.download),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => EditionLibraryScreen(
                                library: _library,
                                api: widget.api,
                              ),
                            ),
                          );
                          await _visual.load(_library);
                          if (!_visual.ready) _visualExperiment = false;
                          if (mounted) updateSheet(() {});
                        },
                      ),
                      SegmentedButton<CaptureMode>(
                        segments: const [
                          ButtonSegment(
                            value: CaptureMode.handheld,
                            label: Text('Na mão'),
                          ),
                          ButtonSegment(
                            value: CaptureMode.precision,
                            label: Text('Alta precisão'),
                          ),
                        ],
                        selected: {_quality.mode},
                        onSelectionChanged: (values) => update(() {
                          _quality.mode = values.single;
                        }),
                      ),
                      Text(
                        _quality.mode == CaptureMode.handheld
                            ? 'Tolera pequenos movimentos ao segurar o celular. Capturar funciona com qualquer cor.'
                            : 'Para celular apoiado ou scanner fixo. Capturar também permite uma leitura manual.',
                      ),
                      SwitchListTile(
                        title: const Text('Captura automática'),
                        subtitle: const Text(
                          'Consulta somente quando a imagem fica estável e o indicador está verde.',
                        ),
                        value: _automatic,
                        onChanged: _monitoring
                            ? (value) => update(() => _automatic = value)
                            : null,
                      ),
                      if (widget.quick)
                        const Text(
                          'O beep confirma uma leitura guardada. Edição e foil são revisados no fim. Para cópias iguais, toque em +1 cópia igual. O som usa o volume de mídia.',
                        ),
                      TextButton.icon(
                        icon: const Icon(Icons.file_download_outlined),
                        label: const Text('Exportar diagnóstico das leituras'),
                        onPressed: () =>
                            exportScanDiagnostics(context, widget.store),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: const Text('Concluir'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      _setRoutePaused(false);
      if (mounted && _foreground) await _startMonitoring();
    }
  }

  Future<void> _flash() async {
    final camera = _camera;
    if (camera == null) return;
    try {
      await camera.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => _torch = !_torch);
    } catch (error) {
      if (mounted) setState(() => _status = 'Lanterna indisponível: $error');
    }
  }

  Widget _capturePreview() => LayoutBuilder(
    builder: (context, constraints) {
      _viewport = Size(constraints.maxWidth, constraints.maxHeight);
      final ratio = _landscapeGuide ? 88 / 63 : 63 / 88;
      final width = math.min(
        constraints.maxWidth * .84,
        math.max(1, constraints.maxHeight - 44) * .90 * ratio,
      );
      final height = width / ratio;
      _guide = Rect.fromLTWH(
        (constraints.maxWidth - width) / 2,
        (constraints.maxHeight - height - 28) / 2,
        width,
        height,
      );
      final camera = _camera;
      final preview = camera?.value.previewSize;
      return ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (camera != null && preview != null && camera.value.isInitialized)
              ClipRect(
                child: SizedBox.expand(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: preview.height,
                      height: preview.width,
                      child: CameraPreview(camera),
                    ),
                  ),
                ),
              ),
            if (_error == null && camera == null)
              const Center(child: CircularProgressIndicator()),
            if (camera != null)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: _focusGuide,
                ),
              ),
            if (camera != null)
              Positioned.fromRect(
                rect: _guide!,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('capture-guide'),
                    decoration: BoxDecoration(
                      border: Border.all(color: _signalColor, width: 3),
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                ),
              ),
            Positioned(
              top: 0,
              left: 12,
              right: 12,
              height: 24,
              child: IgnorePointer(
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 8, color: _signalColor),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _actionNotice ??
                            _error ??
                            (_userPaused
                                ? 'Pausado'
                                : _working
                                ? 'Lendo carta…'
                                : _qualityError ?? _quality.state.message),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (camera != null && _zoomOptions.length >= 2)
              Positioned(
                bottom: 56,
                right: 12,
                child: Tooltip(
                  message: 'Alternar zoom da câmera',
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: const StadiumBorder(
                      side: BorderSide(color: Colors.white24),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('scanner-zoom'),
                      onTap: _working ? null : _cycleZoom,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Text(
                          '${_zoom.toStringAsFixed(1)}x',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              height: 48,
              child: Row(
                key: const ValueKey('scanner-capture-actions'),
                children: [
                  if (widget.quick)
                    SizedBox(
                      width: 72,
                      child: TextButton(
                        onPressed: _routePaused ? null : _pauseOrResume,
                        child: Text(
                          _userPaused ? 'Retomar' : 'Pausar',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  if (widget.quick)
                    Expanded(
                      child: TextButton(
                        onPressed: _userPaused || _routePaused
                            ? null
                            : _skipAttempt,
                        child: const Text(
                          'Pular tentativa',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ),
                  Expanded(
                    child: _pendingPhoto != null && !_working && widget.quick
                        ? TextButton(
                            onPressed: _userPaused ? null : _saveUnresolved,
                            child: const Text(
                              'Guardar foto para revisão',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11),
                            ),
                          )
                        : FilledButton(
                            onPressed: _working || _userPaused || camera == null
                                ? null
                                : _captureManually,
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                            ),
                            child: const Text(
                              'Capturar',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                  ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  String get _lastCardLabel => _drafts.isEmpty
      ? 'Posicione a primeira carta'
      : (_drafts.last.inferred && _drafts.last.selected != null
                ? 'Sugestão: ${_drafts.last.selected!.displayName}'
                : _drafts.last.selected?.displayName) ??
            _drafts.last.recognizedName ??
            (_drafts.last.unresolved
                ? 'Foto não resolvida'
                : 'Impressão pendente');

  Future<void> _moreControls() async {
    if (_copySaving || _undoCopySaving || _routePaused) return;
    _setRoutePaused(true);
    String? action;
    try {
      action = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Controles do scanner',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: const Text('Recolher menu'),
                    ),
                  ],
                ),
                const Text('Leitura pausada enquanto o menu estiver aberto.'),
                if (widget.quick)
                  Text(
                    '${_drafts.length} leituras guardadas · $_unresolvedCount sem sugestão de edição',
                  ),
                if (_drafts.isNotEmpty)
                  ListTile(
                    title: Text(_lastCardLabel),
                    subtitle: _drafts.last.selected == null
                        ? const Text('Edição não identificada — revisar')
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_drafts.last.selected!.setCode.toUpperCase()} · #${_drafts.last.selected!.collectorNumber}',
                              ),
                              PrintChoiceBadge(
                                basis: _drafts.last.printChoiceBasis,
                                needsReview:
                                    _drafts.last.inferred ||
                                    _drafts.last.needsPrintCheck,
                              ),
                            ],
                          ),
                    onTap: () => Navigator.pop(sheet, 'review'),
                  ),
                if (_batchSet != null)
                  Text(
                    'Lote ${_batchSet!.toUpperCase()} · preferência pela básica, sem confirmar edição',
                  ),
                Text(_error ?? _status),
                if (_error != null)
                  TextButton(
                    onPressed: () => Navigator.pop(sheet, 'retry'),
                    child: const Text('Tentar câmera novamente'),
                  ),
                ListTile(
                  leading: const Icon(Icons.speed),
                  title: Text('Modo: ${_profile.label}'),
                  onTap: () => Navigator.pop(sheet, 'profile'),
                ),
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('Ajustes'),
                  onTap: () => Navigator.pop(sheet, 'settings'),
                ),
                ListTile(
                  leading: const Icon(Icons.search),
                  title: const Text('Pesquisar manualmente'),
                  onTap: () => Navigator.pop(sheet, 'manual'),
                ),
                if (widget.quick)
                  ListTile(
                    leading: const Icon(Icons.list_alt),
                    title: const Text('Revisar sessão'),
                    onTap: () => Navigator.pop(sheet, 'review'),
                  ),
                if (widget.quick)
                  ListTile(
                    leading: const Icon(Icons.restart_alt),
                    title: const Text('Resetar sessão'),
                    enabled: !_recovering && _drafts.isNotEmpty,
                    onTap: () => Navigator.pop(sheet, 'reset'),
                  ),
              ],
            ),
          ),
        ),
      );
    } finally {
      _setRoutePaused(false);
    }
    if (!mounted) return;
    switch (action) {
      case 'profile':
        await _pickProfile();
      case 'settings':
        await _settings();
      case 'manual':
        await _manual();
      case 'review':
        await _reviewSession();
      case 'reset':
        await _resetSession();
      case 'retry':
        await _initialize();
    }
  }

  int _quantityFor(ScanDraft? draft) {
    if (draft == null) return 0;
    if (draft.selected == null)
      return _drafts.any((d) => d.id == draft.id) ? 1 : 0;
    return _drafts
        .where(
          (d) =>
              d.selected?.id == draft.selected?.id &&
              d.language == draft.language &&
              d.finish == draft.finish,
        )
        .length;
  }

  Future<void> _editLastMetadata({required bool language}) async {
    if (_working ||
        _routePaused ||
        _unsavedResult ||
        _drafts.isEmpty ||
        _drafts.last.selected == null)
      return;
    final source = _drafts.last, session = _sessionId;
    _setRoutePaused(true);
    try {
      final choice = await showModalBottomSheet<Object>(
        context: context,
        isScrollControlled: true,
        builder: (sheet) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    language
                        ? 'Idioma do cadastro · última leitura'
                        : 'Acabamento · última leitura',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (language)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      'EN é o padrão do cadastro. O texto lido não confirma o idioma físico. Ao alterar, conferimos a mesma edição e número nesse idioma.',
                    ),
                  ),
                if (language)
                  for (final code in [
                    'en',
                    'pt',
                    'es',
                    'fr',
                    'de',
                    'it',
                    'ja',
                    'ko',
                    'zhs',
                    'zht',
                    'ru',
                  ])
                    ListTile(
                      title: Text(languageLabel(code)),
                      selected: source.language == code,
                      onTap: () => Navigator.pop(sheet, code),
                    ),
                if (!language)
                  for (final finish in CardFinish.values)
                    ListTile(
                      title: Text(finishLabel(finish)),
                      enabled: source.selected!.finishes.contains(finish.name),
                      selected: source.finish == finish,
                      onTap: () => Navigator.pop(sheet, finish),
                    ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet),
                  child: const Text('Cancelar'),
                ),
              ],
            ),
          ),
        ),
      );
      if (choice == null || !mounted || session != _sessionId) return;
      setState(() => _metadataSaving = true);
      final changed = ScanDraft.fromRow(source.toRow());
      if (choice is String) {
        final selected = source.selected!;
        final result = choice == selected.language
            ? ScryfallResult(selected)
            : await widget.api.exactPrint(
                selected.setCode,
                selected.collectorNumber,
                choice,
              );
        final card = result.value;
        if (result.stale ||
            card == null ||
            !card.isPaper ||
            card.oracleId != selected.oracleId ||
            card.setCode != selected.setCode ||
            card.collectorNumber != selected.collectorNumber ||
            card.language != choice ||
            !card.finishes.contains(source.finish.name)) {
          throw StateError(
            'Idioma ou acabamento indisponível nesta impressão. A leitura foi mantida.',
          );
        }
        changed.selected = card;
        changed.language = choice;
        changed.languageSource = 'manual';
        if (!changed.candidates.any((c) => c.id == card.id))
          changed.candidates.add(card);
        changed.identity.removeWhere((key) => key.startsWith('print:'));
        changed.identity.add('print:${card.id}');
      } else if (choice is CardFinish) {
        if (!source.selected!.finishes.contains(choice.name)) return;
        changed.foil = choice != CardFinish.nonfoil;
        changed.etched = choice == CardFinish.etched;
      }
      if (!mounted || session != _sessionId) return;
      await widget.store.saveScanDraft(changed);
      if (!mounted || session != _sessionId) return;
      final index = _drafts.indexWhere((d) => d.id == source.id);
      if (index < 0) return;
      setState(() {
        _drafts[index] = changed;
        _measureSession();
        _status = 'Última leitura atualizada.';
      });
      _showActionNotice('Última leitura atualizada.');
    } catch (error) {
      if (mounted)
        _showActionNotice('Não foi possível alterar; a leitura foi mantida.');
    } finally {
      _setRoutePaused(false);
      if (mounted) setState(() => _metadataSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = _drafts.isEmpty ? null : _drafts.last;
    final visible = _savingResult ?? (_liveIdentity == null ? saved : null);
    final canEdit =
        !_working &&
        !_routePaused &&
        !_unsavedResult &&
        saved?.selected != null;
    final compactButton = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(40, 48),
    );
    final languageHelp = switch (saved?.languageSource) {
      'manual' =>
        'Idioma do cadastro escolhido por você; não detectado automaticamente',
      'default_en' ||
      null => 'EN é o padrão do cadastro; idioma físico não verificado',
      _ =>
        'Idioma cadastrado em registro anterior; origem e idioma físico não verificados',
    };
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 48,
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  const Expanded(
                    child: Text(
                      'Scanner',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.quick)
                    IconButton(
                      tooltip: 'Revisar sessão',
                      onPressed: _working ? null : _reviewSession,
                      icon: Badge(
                        label: Text('${_drafts.length}'),
                        child: const Icon(Icons.view_list_outlined),
                      ),
                    ),
                  IconButton(
                    tooltip: _landscapeGuide
                        ? 'Carta em pé'
                        : 'Carta deitada / Rooms',
                    onPressed: _working || _focusing
                        ? null
                        : () {
                            _quality.reset();
                            _foilTracker.reset();
                            _latestFrame = null;
                            _latestSample = null;
                            setState(() => _landscapeGuide = !_landscapeGuide);
                          },
                    icon: Icon(
                      _landscapeGuide
                          ? Icons.crop_portrait
                          : Icons.crop_landscape,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Lanterna',
                    onPressed: _flash,
                    icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SizedBox(
                key: const ValueKey('scanner-preview'),
                width: double.infinity,
                child: _capturePreview(),
              ),
            ),
            SizedBox(
              key: const ValueKey('scanner-controls'),
              height: 112,
              child: Column(
                children: [
                  SizedBox(
                    height: 64,
                    child: ScannerResultCard(
                      draft: visible,
                      identity: _liveIdentity,
                      printedTitle: _livePrintedTitle,
                      photo: _livePhoto,
                      pending: _unsavedResult,
                      saving: _savingResult != null,
                      quantity: _quantityFor(visible),
                      nextPrompt: _nextPrompt,
                      onDetails: canEdit
                          ? () => _reviewSession(editLast: true)
                          : null,
                      copyNotice: _copyNotice == null ? null : 'Desfazer',
                      onUndo: _undoCopySaving ? null : _undoCopy,
                      copyCount: _copyNoticeCount,
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        SizedBox(
                          width: 54,
                          child: Tooltip(
                            message: 'Mais controles',
                            child: TextButton(
                              style: compactButton,
                              onPressed:
                                  _copySaving ||
                                      _metadataSaving ||
                                      _undoCopySaving
                                  ? null
                                  : _moreControls,
                              child: const Text(
                                'Menu',
                                maxLines: 1,
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Tooltip(
                            message: languageHelp,
                            child: TextButton(
                              key: const ValueKey('scanner-language'),
                              style: compactButton,
                              onPressed: canEdit
                                  ? () => _editLastMetadata(language: true)
                                  : null,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    '${(saved?.language ?? 'en').toUpperCase()}${saved?.languageSource == 'manual' ? '' : '*'}',
                                    maxLines: 1,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      height: 1.1,
                                    ),
                                  ),
                                  const Text(
                                    'cadastro',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 8, height: 1.1),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: TextButton(
                            key: const ValueKey('scanner-finish'),
                            style: compactButton,
                            onPressed: canEdit
                                ? () => _editLastMetadata(language: false)
                                : null,
                            child: Text(
                              saved == null ||
                                      saved.finish == CardFinish.nonfoil
                                  ? 'Normal'
                                  : saved.finish == CardFinish.etched
                                  ? 'Etched'
                                  : 'Foil',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Edição / variante da última leitura',
                          onPressed: canEdit
                              ? () => _reviewSession(editLast: true)
                              : null,
                          icon: const Icon(Icons.style_outlined),
                        ),
                        if (widget.quick && saved != null)
                          Expanded(
                            flex: 2,
                            child: TextButton(
                              style: compactButton,
                              onPressed:
                                  _copySaving ||
                                      _metadataSaving ||
                                      _unsavedResult ||
                                      _undoCopySaving ||
                                      _routePaused ||
                                      _userPaused ||
                                      !saved.finishValid
                                  ? null
                                  : _sameCopy,
                              child: const Text(
                                '+1 cópia igual',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
