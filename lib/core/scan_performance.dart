import 'dart:async';

/// Bounded monotonic measurements for one attempt. No OCR text, images or URLs.
class ScanPerformance {
  ScanPerformance({required this.startUs, required this.nowUs});
  final int startUs;
  final int Function() nowUs;
  final _points = <String, int>{};
  final _starts = <String, int>{};
  final _durations = <String, int>{};
  final _counts = <String, int>{};
  static final Object _zoneKey = Object();
  static ScanPerformance? get current =>
      Zone.current[_zoneKey] as ScanPerformance?;
  Future<T> observe<T>(Future<T> Function() action) =>
      runZoned(action, zoneValues: {_zoneKey: this});
  void point(String name) => _points.putIfAbsent(name, () => nowUs() - startUs);
  void add(String name, int microseconds) {
    if (_durations.length >= 24 && !_durations.containsKey(name)) return;
    _durations.update(
      name,
      (n) => n + microseconds.clamp(0, 1 << 50),
      ifAbsent: () => microseconds.clamp(0, 1 << 50),
    );
  }

  void count(String name) =>
      _counts.update(name, (n) => n + 1, ifAbsent: () => 1);
  void event(Map<String, Object?> row) {
    final event = row['event'] as String;
    final at = row['t_us'] as int;
    const pairs = {
      'photo_start': ('photo_done', 'capture_photo'),
      'photo_read_start': ('photo_read_done', 'photo_read'),
      'prepare_start': ('prepare_done', 'preprocess'),
      'title_prepare_start': ('title_prepare_done', 'preprocess'),
      'footer_prepare_start': ('footer_prepare_done', 'preprocess'),
      'native_ocr_start': ('native_ocr_done', 'native_ocr'),
      'footer_native_start': ('footer_native_done', 'native_ocr'),
      'visual_start': ('visual_done', 'candidate_prepare'),
      'lookup_start': ('candidates_ready', 'lookup'),
      'persist_start': ('persist_finish', 'persistence'),
      'stream_resume_start': ('stream_resume_ack', 'resume'),
    };
    if (pairs.containsKey(event)) {
      _starts[event] = at;
      final phase = pairs[event]!.$2;
      if (phase == 'preprocess' || phase == 'native_ocr')
        count('${phase}_started');
    }
    for (final entry in pairs.entries) {
      if (entry.value.$1 == event) {
        final from = _starts.remove(entry.key);
        if (from != null) {
          add(entry.value.$2, at - from);
          if (entry.value.$2 == 'preprocess' || entry.value.$2 == 'native_ocr')
            count('${entry.value.$2}_completed');
        }
      }
    }
    if (event == 'ocr_start') {
      _points.putIfAbsent('acquire', () => at - startUs);
      _starts.putIfAbsent('ocr_total', () => at);
    }
    if (event == 'ocr_done') {
      final from = _starts.remove('ocr_total');
      if (from != null) add('ocr_total', at - from);
    }
    if (event == 'candidates_ready')
      _points.putIfAbsent('candidates', () => at - startUs);
    if (event == 'draft_kept') _points.putIfAbsent('saved', () => at - startUs);
    if (event == 'attempt_end')
      _points.putIfAbsent('finished', () => at - startUs);
  }

  Map<String, Object?> snapshot() => {
    'clock': 'monotonic',
    'milestones_ms': {for (final e in _points.entries) e.key: e.value / 1000},
    'phases_ms': {for (final e in _durations.entries) e.key: e.value / 1000},
    'counts': Map<String, int>.of(_counts),
    'phase_complete': {
      for (final phase in ['preprocess', 'native_ocr'])
        if (_counts.containsKey('${phase}_started'))
          phase:
              _counts['${phase}_started'] ==
              (_counts['${phase}_completed'] ?? 0),
    },
  };
}
