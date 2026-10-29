#!/usr/bin/env python3
"""Summarize local timing exports without images, card names or accuracy claims."""
import argparse
import collections
import json
import math
import statistics
from pathlib import Path

PAIRS = {
    'photo_start': ('photo_done', 'capture_photo'),
    'photo_read_start': ('photo_read_done', 'photo_read'),
    'prepare_start': ('prepare_done', 'preprocess'),
    'native_ocr_start': ('native_ocr_done', 'native_ocr'),
    'footer_native_start': ('footer_native_done', 'native_ocr'),
    'visual_start': ('visual_done', 'candidate_prepare'),
    'lookup_start': ('candidates_ready', 'lookup'),
    'persist_start': ('persist_finish', 'persistence'),
    'stream_resume_start': ('stream_resume_ack', 'resume'),
}


def trace_rows(events):
    groups = collections.defaultdict(list)
    for row in events:
        if 'attempt' in row:
            groups[(row.get('session'), row.get('cycle'), row['attempt'])].append(row)
    rows = []
    for events in groups.values():
        events.sort(key=lambda e: e['t_us'])
        first = next((e for e in events if e['event'] == 'capture_start'), None)
        end = next((e for e in events if e['event'] == 'attempt_end'), None)
        if first is None or end is None:
            continue
        start, points, phases, opened = first['t_us'], {}, {}, {}
        for event in events:
            name, at = event['event'], event['t_us']
            if name in PAIRS:
                opened[name] = at
            for begin, (done, phase) in PAIRS.items():
                if name == done and begin in opened:
                    phases[phase] = phases.get(phase, 0) + max(0, at - opened.pop(begin)) / 1000
            for match, point in [('ocr_start', 'acquire'), ('candidates_ready', 'candidates'), ('draft_kept', 'saved'), ('attempt_end', 'finished')]:
                if name == match:
                    points.setdefault(point, (at - start) / 1000)
        rows.append({'outcome': end.get('outcome', 'unknown'), 'performance': {'milestones_ms': points, 'phases_ms': phases}})
    return rows


def summarize(rows, *, label, environment):
    outcomes = collections.defaultdict(list)
    for row in rows:
        outcomes[row.get('outcome', 'unknown')].append(row)
    result = {'label': label, 'environment': environment, 'attempts': len(rows), 'percentile': 'p50 median; p95 nearest rank', 'outcomes': {}}
    for outcome, entries in sorted(outcomes.items()):
        samples = collections.defaultdict(list)
        for row in entries:
            perf = row.get('performance') or {}
            for kind in ('milestones_ms', 'phases_ms'):
                for name, value in perf.get(kind, {}).items():
                    if kind == 'phases_ms' and perf.get('phase_complete', {}).get(name) is False:
                        continue
                    if isinstance(value, (int, float)) and value >= 0 and math.isfinite(value):
                        samples[f'{kind}.{name}'].append(value)
            points = perf.get('milestones_ms', {})
            if 'first_result_frame' in points and 'first_result' in points:
                samples['frame_delay_ms.first_result'].append(max(0, points['first_result_frame'] - points['first_result']))
            if 'saved_result_frame' in points and 'saved' in points:
                samples['frame_delay_ms.saved_result'].append(max(0, points['saved_result_frame'] - points['saved']))
        metrics = {}
        for name, values in sorted(samples.items()):
            values.sort()
            metrics[name] = {'n': len(values), 'p50_ms': round(statistics.median(values), 3), 'p95_ms': round(values[math.ceil(.95 * len(values)) - 1], 3)}
        result['outcomes'][outcome] = {'n': len(entries), 'metrics': metrics}
    result['limits'] = 'Missing phases stay missing. Duplicate/failure/cancelled attempts are separate from saved reads. No physical accuracy, throughput or competitor comparison is inferred.'
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('--trace', action='store_true', help='JSONL MTG_TRACE events instead of an exported decision journal')
    parser.add_argument('--label', required=True)
    parser.add_argument('--environment', required=True)
    args = parser.parse_args()
    text = args.input.read_text()
    if args.trace:
        rows = trace_rows([json.loads(line.split('MTG_TRACE ', 1)[-1]) for line in text.splitlines() if line.strip()])
    else:
        data = json.loads(text)
        rows = data.get('records', []) if isinstance(data, dict) else data
    print(json.dumps(summarize(rows, label=args.label, environment=args.environment), ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
