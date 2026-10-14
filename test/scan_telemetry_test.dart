import 'package:flutter_test/flutter_test.dart';
import 'package:mtg_vault/recognition/scan_telemetry.dart';

void main() {
  test(
    'Missing guide origin remains unknown; late first frame stays measurable',
    () {
      var now = 100;
      final events = <Map<String, Object?>>[];
      final trace = ScanAttemptTrace(
        session: 's',
        cycle: 2,
        attempt: 3,
        profile: 'balanced',
        captureMode: 'handheld',
        startUs: now,
        nowUs: () => now,
        sink: events.add,
      );
      trace.mark('capture_start');
      now = 200;
      trace.outcome = 'empty_ocr';
      trace.finish();
      trace.finish();
      now = 400;
      trace.mark('stream_first_sample');
      expect(events.length, 3);
      expect(events[1]['outcome'], 'empty_ocr');
      expect(events[2]['elapsed_capture_us'], 300);
      expect(events.every((e) => e['elapsed_entry_estimate_us'] == null), true);
    },
  );
  test(
    'Guide time is explicitly an estimate and inference is not validation',
    () {
      final events = <Map<String, Object?>>[];
      final trace = ScanAttemptTrace(
        session: 's',
        cycle: 1,
        attempt: 1,
        profile: 'fast',
        captureMode: 'precision',
        startUs: 100,
        nowUs: () => 500,
        entryEstimateUs: 50,
        entryKind: 'luminance_presence_heuristic',
        sink: events.add,
      );
      trace.draftId = 'd';
      trace.kept = true;
      trace.outcome = 'draft_kept';
      trace.mark('draft_kept', {'inferred': true, 'engine_ready': false});
      trace.finish();
      expect(events[0]['elapsed_entry_estimate_us'], 450);
      expect(events[0]['engine_ready'], false);
      expect(events[1]['draft_kept'], true);
      expect(events[1]['draft_id'], 'd');
    },
  );
  test('Broken diagnostics sink or clock never aborts scanning', () {
    final trace = ScanAttemptTrace(
      session: 's',
      cycle: 1,
      attempt: 1,
      profile: 'fast',
      captureMode: 'handheld',
      startUs: 0,
      nowUs: () => 10,
      sink: (_) => throw StateError('log unavailable'),
    );
    expect(() {
      trace.mark('persist_finish');
      trace.finish();
    }, returnsNormally);
    final brokenClock = ScanAttemptTrace(
      session: 's',
      cycle: 1,
      attempt: 2,
      profile: 'fast',
      captureMode: 'handheld',
      startUs: 0,
      nowUs: () => throw StateError('clock unavailable'),
    );
    expect(brokenClock.finish, returnsNormally);
  });
}
