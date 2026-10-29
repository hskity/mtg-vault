import 'dart:convert';
import 'package:flutter/foundation.dart';

/// Local opt-in diagnostics. No photos/OCR body, network upload or growing event buffer.
abstract final class ScanTelemetry {
  static const enabled = bool.fromEnvironment(
    'MTG_DIAGNOSTICS',
    defaultValue: false,
  );
  static void emit(String event, Map<String, Object?> data) {
    if (enabled) output({'schema': 1, 'event': event, ...data});
  }

  static void output(Map<String, Object?> data) {
    try {
      debugPrintSynchronously(
        'MTG_TRACE ${jsonEncode({'wall_utc_ms': DateTime.now().millisecondsSinceEpoch, ...data})}',
      );
    } catch (_) {
      /* Diagnostics never prevent capturing or leaving. */
    }
  }
}

class ScanAttemptTrace {
  ScanAttemptTrace({
    required this.session,
    required this.cycle,
    required this.attempt,
    required this.profile,
    required this.captureMode,
    required this.startUs,
    required this.nowUs,
    this.entryEstimateUs,
    this.entryKind,
    this.sink = _defaultTraceSink,
  });
  final String session, profile, captureMode;
  final int cycle, attempt, startUs;
  final int? entryEstimateUs;
  final String? entryKind;
  final int Function() nowUs;
  final void Function(Map<String, Object?>) sink;
  String outcome = 'in_progress';
  String? draftId;
  bool kept = false, _ended = false;
  void mark(String event, [Map<String, Object?> data = const {}]) {
    try {
      final at = nowUs();
      sink({
        'schema': 1,
        'session': session,
        'cycle': cycle,
        'attempt': attempt,
        'profile': profile,
        'capture_mode': captureMode,
        'event': event,
        't_us': at,
        'capture_start_us': startUs,
        'elapsed_capture_us': at - startUs,
        'entry_estimate_us': entryEstimateUs,
        'entry_kind': entryKind,
        'elapsed_entry_estimate_us': entryEstimateUs == null
            ? null
            : at - entryEstimateUs!,
        'draft_id': draftId,
        ...data,
      });
    } catch (_) {
      /* A diagnostics sink cannot alter persistence or camera state. */
    }
  }

  void finish() {
    if (_ended) return;
    _ended = true;
    mark('attempt_end', {'outcome': outcome, 'draft_kept': kept});
  }
}

void _defaultTraceSink(Map<String, Object?> row) {
  if (ScanTelemetry.enabled) ScanTelemetry.output(row);
}
