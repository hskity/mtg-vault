import 'frame_quality.dart';

/// Tremor e OCR vazio não liberam uma cópia: exige outra identidade ou guia vazio.
class QuickScanGate {
  Set<String> _identities = {};
  FrameSample? _reference;
  FrameSample? _skippedReference;
  Duration? _blankSince, _lastFrame, _lastProbe;
  Duration? _changedSince, _cardChangedSince;
  double structureDelta = 0;
  String waitReason = 'initial';
  bool _removed = false;
  bool _skipped = false;
  bool _changedCard = false;
  void restore(Iterable<String> identity) {
    _identities = identity.toSet();
    _reference = null;
    _skippedReference = null;
    _removed = false;
    _skipped = false;
    _changedSince = null;
    _cardChangedSince = null;
    _changedCard = false;
    _blankSince = _lastFrame = _lastProbe = null;
  }

  void observe(FrameSample sample, Duration now) {
    final structural = _reference == null
        ? 0.0
        : sample.structuralDifference(_reference!);
    structureDelta = structural;
    if (_skipped) {
      _skippedReference ??= sample;
      final reference = _skippedReference;
      if (reference != null &&
          (sample.handheldDifference(reference, inset: .12) > 26 ||
              sample.structuralDifference(reference) > 18)) {
        _changedSince ??= now;
        if (now - _changedSince! >= const Duration(milliseconds: 320)) {
          _skipped = false;
          _changedSince = null;
        }
      } else {
        _changedSince = null;
      }
    }
    if (_identities.isEmpty) return;
    _reference ??= sample;
    if (_lastFrame == null ||
        now - _lastFrame! > const Duration(milliseconds: 600)) {
      _blankSince = null;
      _cardChangedSince = null;
      _changedCard = false;
    }
    if (sample.brightness > 20 &&
        sample.brightness < 245 &&
        (sample.handheldDifference(_reference!, inset: .12) > 26 ||
            structural > 18)) {
      _cardChangedSince ??= now;
      if (now - _cardChangedSince! >=
          Duration(milliseconds: structural > 18 ? 160 : 320)) {
        _changedCard = true;
      }
    } else {
      _cardChangedSince = null;
      if (!_removed) _changedCard = false;
    }
    _lastFrame = now;
    final blank =
        sample.brightness > 20 &&
        sample.brightness < 245 &&
        sample.contrast < 10 &&
        sample.detail < 5 &&
        sample.handheldDifference(_reference!) > 18;
    if (blank) {
      _blankSince ??= now;
      if (now - _blankSince! >= const Duration(milliseconds: 320))
        _removed = true;
      if (_removed) _skipped = false;
    } else {
      _blankSince = null;
    }
  }

  bool shouldRead(FrameSample? sample, Duration now) {
    if (_skipped) {
      waitReason = 'skipped_waiting_change';
      return false;
    }
    final structuralChange = _changedCard && structureDelta > 18;
    if (_lastProbe != null &&
        now - _lastProbe! <
            Duration(milliseconds: structuralChange ? 240 : 900)) {
      waitReason = 'processing_cooldown';
      return false;
    }
    if (_identities.isEmpty ||
        _removed ||
        _reference == null ||
        sample == null) {
      waitReason = _removed ? 'new_entry' : 'initial';
      return true;
    }
    if (_changedCard ||
        sample.structuralDifference(_reference!) > 18 ||
        sample.handheldDifference(_reference!, inset: .12) > 14) {
      waitReason = 'visual_change';
      return true;
    }
    final probe =
        _lastProbe == null || now - _lastProbe! >= const Duration(seconds: 3);
    waitReason = probe ? 'safety_probe' : 'same_structure';
    return probe;
  }

  void probed(Duration now) => _lastProbe = now;
  bool get waitingForChange => _skipped;
  bool get changedCard => _changedCard;
  void retry() {
    _skipped = false;
    _skippedReference = null;
    _changedSince = null;
    _lastProbe = null;
  }

  void skip(FrameSample? reference) {
    _skippedReference = reference;
    _skipped = true;
    _changedSince = null;
    _lastProbe = null;
  }

  bool canAccept(Iterable<String> identity) =>
      !_skipped &&
      (_removed ||
          _identities.isEmpty ||
          !identity.any(_identities.contains) ||
          (_changedCard &&
              _identities.any((id) => id.startsWith('print:')) &&
              identity.any((id) => id.startsWith('print:')) &&
              !identity.any(
                (id) => id.startsWith('print:') && _identities.contains(id),
              )));
  void accept(Iterable<String> identity, FrameSample? reference) {
    _identities = identity.toSet();
    _reference = reference;
    _removed = false;
    _blankSince = null;
    _changedCard = false;
    _cardChangedSince = null;
    _skipped = false;
    _skippedReference = null;
  }
}
