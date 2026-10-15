#!/usr/bin/env python3
"""Stream MTG_TRACE to disk without clearing logcat or retaining events in RAM."""
import argparse
from collections import deque
import json
import shutil
import subprocess
import threading
import time
from pathlib import Path


def parse_line(line):
    marker = 'MTG_TRACE '
    if marker not in line:
        for source in ('MTG_SCAN', 'MTG_OCR', 'MTG_API', 'MTG_IMAGES'):
            if source + ' ' in line:
                return {'schema': 1, 'event': 'legacy_diag', 'source': source,
                        'message': line.split(source + ' ', 1)[1].strip()[:4096],
                        'collector_wall_utc_ms': int(time.time()*1000)}
        return None
    try:
        event = json.loads(line.split(marker, 1)[1])
        if isinstance(event, dict) and event.get('schema') == 1 and 'event' in event:
            return event
    except (ValueError, TypeError):
        pass
    return {'schema': 1, 'event': 'trace_parse_error', 'raw_characters': len(line),
            'collector_wall_utc_ms': int(time.time()*1000)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--adb', default=shutil.which('adb'))
    parser.add_argument('--serial', help='Required only if several devices are connected')
    parser.add_argument('--input', type=Path, help='Convert an existing logcat instead of using a phone')
    parser.add_argument('--sample-every', type=int, default=10)
    parser.add_argument('--reconnect-delay', type=float, default=1.0)
    args = parser.parse_args()
    if not 0 < args.reconnect_delay <= 5:
        parser.error('reconnect-delay must be positive and at most five seconds')
    if args.sample_every < 0:
        parser.error('sample-every must be zero (off) or positive')
    if args.output.exists():
        parser.error('Output exists; choose a new session file to preserve the evidence')
    if not args.input and not args.adb:
        parser.error('adb not found; activate the local MTG environment first')
    adb = [args.adb] + (['-s', args.serial] if args.serial else [])
    process = None
    stream = None
    args.output.parent.mkdir(parents=True, exist_ok=True)
    lock = threading.Lock()
    sampler = None
    count = 0
    with args.output.open('x', encoding='utf-8') as output:
        def write(event):
            with lock:
                output.write(json.dumps(event, ensure_ascii=False) + '\n')
                output.flush()

        def sample():
            event = {'schema': 1, 'event': 'device_sample', 'wall_utc_ms': int(time.time()*1000)}
            # Bounded, read-only diagnostics off the logcat-reader thread.
            for name, command in [('meminfo', ['dumpsys', 'meminfo', 'br.com.henrique.mtg_vault']),
                                  ('thermal', ['dumpsys', 'thermalservice'])]:
                try:
                    result = subprocess.run(adb + ['shell'] + command, timeout=8,
                                            capture_output=True, text=True)
                    event[name] = result.stdout[-32000:] if result.returncode == 0 else None
                    event[name + '_returncode'] = result.returncode
                except (OSError, subprocess.TimeoutExpired):
                    event[name] = None
            write(event)

        try:
            if args.input:
                stream = args.input.open(encoding='utf-8', errors='replace')
            else:
                check = subprocess.run(adb + ['get-state'], capture_output=True, text=True, timeout=10)
                if check.returncode or check.stdout.strip() != 'device':
                    raise RuntimeError('Connect and authorize one Android device: ' + check.stderr.strip())
            print('Collecting local diagnostics; stop with Ctrl+C after scanning AND review.', flush=True)
            recent = deque(maxlen=2048)
            seen = set()
            last_epoch = None
            replay = False
            while True:
                if not args.input:
                    process = subprocess.Popen(adb + ['logcat', '-v', 'epoch', '-T', '10000' if replay else '1', 'flutter:D', '*:S'],
                                               stdout=subprocess.PIPE, text=True, errors='replace')
                    stream = process.stdout
                resume_epoch = last_epoch
                for line in stream:
                    try: epoch = float(line.split()[0])
                    except (ValueError, IndexError): epoch = None
                    if replay and epoch is not None and resume_epoch is not None and epoch < resume_epoch:
                        continue
                    if epoch is not None: last_epoch = max(last_epoch or epoch, epoch)
                    event = parse_line(line)
                    if event is None: continue
                    key = line.strip()
                    if key in seen: continue
                    if len(recent) == recent.maxlen: seen.discard(recent[0])
                    recent.append(key); seen.add(key)
                    if epoch is not None: event['logcat_epoch_seconds'] = epoch
                    write(event)
                    if event['event'] == 'capture_start':
                        count += 1
                        if not args.input and args.sample_every and count % args.sample_every == 0:
                            if sampler is None or not sampler.is_alive():
                                sampler = threading.Thread(target=sample)
                                sampler.start()
                if args.input: break
                stream.close()
                code = process.wait(timeout=5)
                write({'schema': 1, 'event': 'collector_connection_lost',
                       'collector_wall_utc_ms': int(time.time()*1000), 'returncode': code,
                       'last_logcat_epoch_seconds': last_epoch})
                delay = args.reconnect_delay
                while True:
                    time.sleep(delay)
                    try:
                        state = subprocess.run(adb + ['get-state'], timeout=5, capture_output=True, text=True)
                        connected = state.returncode == 0 and state.stdout.strip() == 'device'
                    except (OSError, subprocess.TimeoutExpired): connected = False
                    if connected: break
                    delay = min(5, delay*2)
                replay = True
                write({'schema': 1, 'event': 'collector_reconnected',
                       'collector_wall_utc_ms': int(time.time()*1000), 'replay_max_lines': 10000,
                       'limits': 'Android buffer is bounded; reconnection does not prove complete coverage.'})
        except KeyboardInterrupt:
            pass
        finally:
            if process:
                process.terminate()
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=5)
            if stream:
                stream.close()
            if sampler:
                sampler.join(timeout=18)
        print(f'Saved {count} capture starts to {args.output}')


if __name__ == '__main__':
    main()
