import 'frame_quality.dart';

/// Tremor e OCR vazio não liberam uma cópia: exige outra identidade ou guia vazio.
class QuickScanGate {
  Set<String> _identities = {};
  FrameSample? _reference;
  FrameSample? _skippedReference;
  Duration? _blankSince, _lastFrame, _lastProbe;
  Duration? _changedSince, _cardChangedSince;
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
    if (_skipped) {
      _skippedReference ??= sample;
      final reference = _skippedReference;
      if (reference != null && sample.handheldDifference(reference) > 26) {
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
        sample.handheldDifference(_reference!) > 26) {
      _cardChangedSince ??= now;
      if (now - _cardChangedSince! >= const Duration(milliseconds: 320)) {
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
    if (_skipped) return false;
    if (_lastProbe != null &&
        now - _lastProbe! < const Duration(milliseconds: 900))
      return false;
    if (_identities.isEmpty || _removed || _reference == null || sample == null)
      return true;
    return sample.handheldDifference(_reference!) > 14 ||
        _lastProbe == null ||
        now - _lastProbe! >= const Duration(seconds: 3);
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
