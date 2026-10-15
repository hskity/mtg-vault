import json
import tempfile
import unittest
from pathlib import Path
from subprocess import run
import sys
import signal
import subprocess
import time
from collect_scan_session import parse_line
from summarize_scan_trace import summarize


def event(event_name, at, attempt=1, **data):
    return {'schema': 1, 'event': event_name, 't_us': at, 'wall_utc_ms': at//1000,
            'session': 's', 'cycle': 1, 'attempt': attempt, **data}


class TraceTest(unittest.TestCase):
    def test_live_collector_recovers_connection_and_deduplicates_replayed_line(self):
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            counter = temp/'counter'
            fake = temp/'fake-adb'
            line = '100.001 flutter: MTG_TRACE ' + json.dumps(event('capture_start', 0))
            next_line = '100.002 flutter: MTG_TRACE ' + json.dumps(event('attempt_end', 1000, outcome='error', draft_kept=False))
            fake.write_text(f'''#!/usr/bin/env python3
import sys,time
from pathlib import Path
if 'get-state' in sys.argv:
 print('device');sys.exit(0)
p=Path({str(counter)!r});n=int(p.read_text()) if p.exists() else 0;p.write_text(str(n+1))
print({line!r},flush=True)
if n==0:sys.exit(1)
print({next_line!r},flush=True)
time.sleep(20)
''')
            fake.chmod(0o755)
            output = temp/'trace.jsonl'
            with (temp/'runner.log').open('w') as log:
                process = subprocess.Popen([sys.executable, str(Path(__file__).parent/'collect_scan_session.py'),
                    '--adb', str(fake), '--output', str(output), '--reconnect-delay', '.05', '--sample-every', '0'],
                    stdout=log, stderr=log)
                try:
                    deadline = time.monotonic()+5
                    while time.monotonic()<deadline:
                        if output.exists() and 'attempt_end' in output.read_text(): break
                        time.sleep(.05)
                    process.send_signal(signal.SIGINT)
                    self.assertEqual(process.wait(timeout=8), 0)
                    events = [json.loads(line) for line in output.read_text().splitlines()]
                    names = [e['event'] for e in events]
                    self.assertEqual(names.count('capture_start'), 1)
                    self.assertEqual(names.count('attempt_end'), 1)
                    self.assertEqual(names.count('collector_connection_lost'), 1)
                    self.assertEqual(names.count('collector_reconnected'), 1)
                    self.assertEqual(summarize(events)[1]['collector_connection_losses'], 1)
                finally:
                    if process.poll() is None: process.kill(); process.wait(timeout=5)

    def test_losses_missing_origin_and_incomplete_trace_are_not_filtered(self):
        events = [event('capture_start', 0), event('ocr_start', 1000),
                  event('ocr_done', 11000), event('attempt_end', 12000, outcome='empty_ocr', draft_kept=False),
                  event('capture_start', 20000, attempt=2),
                  event('persist_finish', 30000, attempt=2, draft_id='discarded'),
                  event('attempt_end', 40000, attempt=2, outcome='discarded_after_write', draft_kept=False),
                  event('capture_start', 50000, attempt=3)]
        rows, report = summarize(events)
        self.assertEqual(report['capture_attempts'], 3)
        self.assertEqual(report['drafts_kept'], 0)
        self.assertEqual(report['phases']['ocr_total_ms']['missing'], 2)
        self.assertEqual(report['outcomes']['unfinished_trace'], 1)
        self.assertTrue(all(r['entry_estimate_to_feedback_ms'] is None for r in rows))
        self.assertIsNone(report['accuracy'])

    def test_inferred_suggestion_becomes_ready_only_after_persisted_review(self):
        events = [event('capture_start', 0), event('name_hint', 1000, name='Bolt', validated=False),
                  event('draft_kept', 3000, draft_id='d', print_id='p', engine_ready=False),
                  event('attempt_end', 4000, outcome='draft_kept', draft_kept=True)]
        truth = [{'physical_index': '1', 'expected_print_id': 'p', 'draft_id': 'd'},
                 {'physical_index': '2', 'expected_print_id': 'other', 'draft_id': ''}]
        _, report = summarize(events, truth, 120)
        self.assertEqual(report['accuracy']['correct_ready_prints'], 0)
        events.append({'event': 'review_persisted', 'draft_id': 'd', 'print_id': 'p', 'engine_ready': True})
        _, report = summarize(events, truth, 120)
        self.assertEqual(report['accuracy']['correct_print_fraction'], .5)
        self.assertEqual(report['accuracy']['correct_prints_per_minute'], .5)
        self.assertEqual(report['engine_ready_at_capture'], 0)
        events.append({'event': 'review_removed', 'draft_id': 'd'})
        self.assertEqual(summarize(events, truth)[1]['accuracy']['correct_ready_prints'], 0)

    def test_copy_is_separate_from_capture_and_can_be_undone(self):
        events = [{'event': 'copy_kept', 'session': 's', 'draft_id': 'copy', 'print_id': 'p', 'engine_ready': True}]
        truth = [{'physical_index': '1', 'expected_print_id': 'p', 'draft_id': 'copy'}]
        report = summarize(events, truth)[1]
        self.assertEqual(report['capture_attempts'], 0)
        self.assertEqual(report['extra_kept'], {'copy_kept': 1})
        self.assertEqual(report['accuracy']['correct_ready_prints'], 1)
        self.assertIsNone(report['accuracy']['correct_prints_per_minute'])
        events.append({'event': 'copy_undone', 'draft_id': 'copy'})
        self.assertEqual(summarize(events, truth)[1]['accuracy']['correct_ready_prints'], 0)

    def test_session_and_cycle_identifiers_prevent_attempt_collisions(self):
        a, b = event('capture_start', 0), event('capture_start', 0)
        b['cycle'] = 2
        c = event('capture_start', 0)
        c['session'] = 'other'
        self.assertEqual(len(summarize([a, b, c])[0]), 3)
        self.assertEqual(len(summarize([a, b, c], session='s')[0]), 2)

    def test_truth_cannot_count_one_draft_twice(self):
        with self.assertRaises(ValueError):
            summarize([], [{'physical_index': str(i), 'expected_print_id': 'p', 'draft_id': 'd'} for i in range(2)])

    def test_collector_and_export_cli_preserve_nullable_results(self):
        self.assertIsNone(parse_line('unrelated log'))
        self.assertEqual(parse_line('flutter MTG_TRACE incomplete')['event'], 'trace_parse_error')
        self.assertEqual(parse_line('flutter: MTG_API /cards/named cache=memory')['source'], 'MTG_API')
        report = summarize([parse_line('flutter MTG_TRACE incomplete')])[1]
        self.assertEqual(report['unparseable_trace_lines'], 1)
        with tempfile.TemporaryDirectory() as temp:
            temp = Path(temp)
            raw = temp/'log.txt'
            raw.write_text('\n'.join('flutter: MTG_TRACE ' + json.dumps(e) for e in
                          [event('capture_start', 0), event('attempt_end', 1000, outcome='error', draft_kept=False)]))
            trace = temp/'trace.jsonl'
            tools = Path(__file__).parent
            run([sys.executable, str(tools/'collect_scan_session.py'), '--input', str(raw), '--output', str(trace)], check=True)
            run([sys.executable, str(tools/'summarize_scan_trace.py'), str(trace), '--output-prefix', str(temp/'result')], check=True)
            report = json.loads((temp/'result.json').read_text())
            self.assertEqual(report['outcomes'], {'error': 1})
            self.assertIsNone(report['phases']['capture_to_kept_ms']['median_ms'])
            self.assertIn('error', (temp/'result.csv').read_text())
            retry = run([sys.executable, str(tools/'collect_scan_session.py'), '--input', str(raw), '--output', str(trace)], capture_output=True)
            self.assertNotEqual(retry.returncode, 0)
            self.assertEqual(len(trace.read_text().splitlines()), 2)


if __name__ == '__main__':
    unittest.main()
