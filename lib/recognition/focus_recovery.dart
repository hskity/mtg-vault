import 'frame_quality.dart';

/// A bounded request heuristic, not a measurement of the lens/AF state.
/// No focus churn on motion, darkness, glare or a uniform empty guide.
class FocusRecovery {
  FrameSample? _previous;
  Duration? _lastFrame, _stableSince, _sharpSince, _lastRequest;
  Duration settleUntil = Duration.zero;
  double _bestDetail = 0;
  int _attempts = 0;
  String reason = 'initial';
  double detail = 0, contrast = 0, brightness = 0;

  void reset() {
    _previous = null;
    _lastFrame = _stableSince = _sharpSince = _lastRequest = null;
    settleUntil = Duration.zero;
    _bestDetail = 0;
    _attempts = 0;
    reason = 'initial';
  }

  void requested(Duration now, {bool automatic = false}) {
    _lastRequest = now;
    if (automatic) _attempts++;
    _stableSince = _sharpSince = null;
    settleUntil = now + const Duration(milliseconds: 450);
  }

  bool observe(FrameSample full, Duration now) {
    final sample = full.focusInterior;
    detail = sample.detail;
    contrast = sample.contrast;
    brightness = sample.brightness;
    final previous = _previous;
    final fresh =
        _lastFrame != null &&
        now - _lastFrame! <= const Duration(milliseconds: 600);
    _previous = sample;
    _lastFrame = now;
    if (brightness < 35 || brightness > 225 || contrast < 12) {
      _stableSince = _sharpSince = null;
      reason = 'lighting_or_low_texture';
      return false;
    }
    if (!fresh || previous == null || sample.handheldDifference(previous) > 6) {
      _stableSince = _sharpSince = null;
      reason = 'moving';
      return false;
    }
    final soft =
        detail < 7 || (_bestDetail >= 12 && detail < _bestDetail * .45);
    if (!soft) {
      _bestDetail = detail > _bestDetail ? detail : _bestDetail * .995;
      _stableSince = null;
      _sharpSince ??= now;
      if (now - _sharpSince! >= const Duration(seconds: 1)) _attempts = 0;
      reason = 'detail_present';
      return false;
    }
    _sharpSince = null;
    _stableSince ??= now;
    reason = 'persistent_low_detail';
    if (now < settleUntil ||
        now - _stableSince! < const Duration(milliseconds: 900) ||
        (_lastRequest != null &&
            now - _lastRequest! < const Duration(seconds: 4)) ||
        _attempts >= 2)
      return false;
    reason = 'recovery_eligible';
    return true;
  }
}
