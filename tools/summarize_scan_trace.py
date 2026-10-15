#!/usr/bin/env python3
"""Export attempts, losses, nullable phase timing and separate ground-truth accuracy."""
import argparse
import csv
import json
import math
import statistics
from collections import Counter, defaultdict
from pathlib import Path

PHASES = {
    'stop_ms': ('stream_stop_start', 'stream_stop_done'),
    'photo_ms': ('photo_start', 'photo_done'),
    'photo_read_ms': ('photo_read_start', 'photo_read_done'),
    'prepare_ms': ('prepare_start', 'prepare_done'),
    'ocr_file_ms': ('ocr_file_write_start', 'ocr_file_write_done'),
    'native_ocr_ms': ('native_ocr_start', 'native_ocr_done'),
    'footer_prepare_ms': ('footer_prepare_start', 'footer_prepare_done'),
    'footer_file_ms': ('footer_file_start', 'footer_file_done'),
    'footer_native_ms': ('footer_native_start', 'footer_native_done'),
    'footer_retry_ms': ('footer_retry_start', 'footer_retry_done'),
    'ocr_total_ms': ('ocr_start', 'ocr_done'),
    'visual_ms': ('visual_start', 'visual_done'),
    'lookup_ms': ('lookup_start', 'candidates_ready'),
    'persist_ms': ('persist_start', 'persist_finish'),
    'resume_ack_ms': ('stream_resume_start', 'stream_resume_ack'),
    'capture_to_name_ms': ('capture_start', 'name_hint'),
    'capture_to_candidates_ms': ('capture_start', 'candidates_ready'),
    'capture_to_engine_ready_ms': ('capture_start', 'print_engine_ready'),
    'capture_to_kept_ms': ('capture_start', 'draft_kept'),
    'capture_to_feedback_request_ms': ('capture_start', 'feedback_requested'),
    'capture_to_feedback_command_ms': ('capture_start', 'feedback_command_done'),
    'capture_to_first_sample_ms': ('capture_start', 'stream_first_sample'),
    'capture_to_next_eligible_ms': ('capture_start', 'next_capture_eligible'),
}


def delta(events, first, last):
    a, b = events.get(first, {}).get('t_us'), events.get(last, {}).get('t_us')
    return (b-a)/1000 if isinstance(a, int) and isinstance(b, int) and b >= a else None


def stats(values, denominator):
    values = sorted(v for v in values if v is not None)
    return {'measured': len(values), 'missing': denominator-len(values),
            'median_ms': statistics.median(values) if values else None,
            'p95_ms': values[math.ceil(.95*len(values))-1] if values else None}


def summarize(events, truth=None, duration_seconds=None, session=None):
    groups = defaultdict(list)
    for e in events:
        if e.get('event') == 'device_sample':
            continue
        if all(k in e for k in ('session', 'cycle', 'attempt')):
            if session is None or e['session'] == session:
                groups[(e['session'], e['cycle'], e['attempt'])].append(e)
    rows = []
    drafts = set()
    for key, items in groups.items():
        phases = {e['event']: e for e in items}
        start = phases.get('capture_start')
        if start is None:
            continue
        end, kept = phases.get('attempt_end', {}), phases.get('draft_kept', {})
        row = {'session': key[0], 'cycle': key[1], 'attempt': key[2],
               'profile': start.get('profile'), 'capture_mode': start.get('capture_mode'),
               'start_us': start.get('t_us'), 'start_wall_ms': start.get('wall_utc_ms'),
               'outcome': end.get('outcome', 'unfinished_trace'),
               'draft_kept': end.get('draft_kept', False),
               'draft_id': kept.get('draft_id'), 'suggested_print_id': kept.get('print_id'),
               'engine_ready_at_capture': kept.get('engine_ready', False),
               'entry_kind': start.get('entry_kind'),
               'name_hint': phases.get('name_hint', {}).get('name')}
        # Persist_finish alone is not acceptance; removed/superseded rows remain losses.
        if row['draft_kept'] and row['draft_id']:
            drafts.add(row['draft_id'])
        row.update({name: delta(phases, *pair) for name, pair in PHASES.items()})
        feedback = phases.get('feedback_requested', {})
        estimate = feedback.get('elapsed_entry_estimate_us')
        row['entry_estimate_to_feedback_ms'] = estimate/1000 if isinstance(estimate, int) and estimate >= 0 else None
        rows.append(row)
    rows.sort(key=lambda r: (r['session'], r['cycle'], r['start_us'] or 0))
    per_session = defaultdict(list)
    for row in rows:
        per_session[(row['session'], row['cycle'])].append(row)
    for group in per_session.values():
        for i, row in enumerate(group):
            row['segment'] = ('start', 'middle', 'end')[min(2, i*3//len(group))]
    extra_kept = [e for e in events if e.get('event') in ('copy_kept', 'manual_kept', 'unresolved_kept')
                  and (session is None or e.get('session') == session)]
    drafts.update(e['draft_id'] for e in extra_kept if e.get('draft_id'))
    timing = list(PHASES) + ['entry_estimate_to_feedback_ms']
    report = {'capture_attempts': len(rows), 'outcomes': dict(Counter(r['outcome'] for r in rows)),
              'drafts_kept': sum(bool(r['draft_kept']) for r in rows),
              'engine_ready_at_capture': sum(bool(r['engine_ready_at_capture']) for r in rows),
              'extra_kept': dict(Counter(e['event'] for e in extra_kept)),
              'collector_connection_losses': sum(e.get('event') == 'collector_connection_lost' for e in events),
              'collector_reconnections': sum(e.get('event') == 'collector_reconnected' for e in events),
              'unparseable_trace_lines': sum(e.get('event') == 'trace_parse_error' for e in events),
              'legacy_lines': dict(Counter(e.get('source') for e in events if e.get('event') == 'legacy_diag')),
              'device_samples': sum(e.get('event') == 'device_sample' for e in events),
              'phases': {k: stats([r[k] for r in rows], len(rows)) for k in timing},
              'segments': {}, 'accuracy': None,
              'limits': ['Guide entry is a sampled luminance estimate, not physical entry.',
                         'Name, suggestion, beep and engine_ready are not ground truth.',
                         'Feedback command completion is not an observed audible beep.',
                         'First sample and next eligible attempt are distinct; human swap time remains included.',
                         'Missing/failed/unfinished phases remain null; no zero latency is invented.',
                         'Diagnostic logging and device sampling add overhead; use matching builds for comparisons.']}
    for segment in ('start', 'middle', 'end'):
        subset = [r for r in rows if r['segment'] == segment]
        report['segments'][segment] = {'attempts': len(subset), 'outcomes': dict(Counter(r['outcome'] for r in subset)),
                                      'phases': {k: stats([r[k] for r in subset], len(subset)) for k in timing}}
    if truth is not None:
        observed = {}
        for e in events:
            draft = e.get('draft_id')
            if draft not in drafts:
                continue
            if e['event'] in ('draft_kept', 'review_persisted', 'copy_kept', 'manual_kept', 'unresolved_kept'):
                observed[draft] = (e.get('print_id'), bool(e.get('engine_ready')))
            elif e['event'] == 'collection_committed':
                observed[draft] = (e.get('print_id'), True)
            elif e['event'] in ('review_removed', 'copy_undone'):
                observed[draft] = (None, False)
        ids = [t['physical_index'] for t in truth]
        if len(set(ids)) != len(ids) or any(not t['expected_print_id'].strip() for t in truth):
            raise ValueError('Ground truth needs unique physical_index and nonempty expected_print_id on every row')
        linked = [t.get('draft_id', '').strip() for t in truth if t.get('draft_id', '').strip()]
        if len(set(linked)) != len(linked):
            raise ValueError('A draft cannot validate two physical cards')
        correct = sum(observed.get(t.get('draft_id', '').strip()) == (t['expected_print_id'].strip(), True) for t in truth)
        report['accuracy'] = {'physical_cards': len(truth), 'correct_ready_prints': correct,
                              'not_correct_or_pending': len(truth)-correct,
                              'correct_print_fraction': correct/len(truth) if truth else None,
                              'declared_scan_plus_review_seconds': duration_seconds,
                              'correct_prints_per_minute': correct*60/duration_seconds if duration_seconds else None}
    return rows, report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('--output-prefix', required=True, type=Path)
    parser.add_argument('--session')
    parser.add_argument('--ground-truth', type=Path)
    parser.add_argument('--duration-seconds', type=float, help='Actual entire lot plus review, from an external stopwatch')
    args = parser.parse_args()
    if args.duration_seconds is not None and (not math.isfinite(args.duration_seconds) or args.duration_seconds <= 0):
        parser.error('duration-seconds must be finite and positive')
    with args.input.open(encoding='utf-8') as stream:
        events = [json.loads(line) for line in stream if line.strip()]
    truth = None
    if args.ground_truth:
        with args.ground_truth.open(encoding='utf-8-sig', newline='') as stream:
            truth = list(csv.DictReader(stream))
    rows, report = summarize(events, truth, args.duration_seconds, args.session)
    args.output_prefix.parent.mkdir(parents=True, exist_ok=True)
    csv_path = Path(str(args.output_prefix) + '.csv')
    json_path = Path(str(args.output_prefix) + '.json')
    if csv_path.exists() or json_path.exists():
        parser.error('Summary exists; choose a new prefix to preserve evidence')
    with csv_path.open('x', encoding='utf-8', newline='') as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]) if rows else ['session', 'attempt', 'outcome'])
        writer.writeheader()
        writer.writerows(rows)
    json_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    print(f'{len(rows)} attempts; accuracy requires ground truth, throughput also requires total review duration.')


if __name__ == '__main__':
    main()
