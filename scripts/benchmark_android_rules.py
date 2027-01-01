#!/usr/bin/env python3
"""Cold-start the installed Android rule benchmark and export numeric readings.

Build scripts/verify_memory_budget.dart in Release mode. Only the isolated
.memorybench package is stopped and launched. No app data or logs are cleared.
"""

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import statistics
import time

from verify_android_device import run, verify_apk


PACKAGE = 'com.blueokanna.arcadiaplus.memorybench'
COMPONENT = PACKAGE + '/com.blueokanna.arcadiaplus.MainActivity'
BUDGET = 300_000_000
PEAKS = ('noticePeakBytes', 'firstDashboardPeakBytes', 'dashboardPeakBytes',
         'providerPeakBytes', 'initializedPeakBytes', 'startedPeakBytes', 'peakRssBytes')
STAGES = ('dashboardMemory', 'beforeProviderMemory', 'providerMemory', 'runningMemory', 'stoppedMemory')
LOG_LINE = re.compile(r'^\d\d-\d\d\s+\d\d:\d\d:\d\d\.\d+\s+(\d+)\s+\d+\s+\w\s+'
                      r'(ActivityManager|flutter)\s*:\s*(.*)$')
START = re.compile(r'Start proc (\d+):' + re.escape(PACKAGE) + r'/')


def number(row, key, minimum=1):
    value = row.get(key) if isinstance(row, dict) else None
    if type(value) is not int or value < minimum:
        raise ValueError(f'Invalid benchmark counter {key}')
    return value


def sample(row, entries):
    """Keep only known counters. Unsupported kernel counters remain absent."""
    counters = (*PEAKS, 'entries', 'requests', 'ruleHits', 'providerMicros', 'coreHeapBytes', 'budgetBytes')
    result = {key: number(row, key) for key in counters}
    if result['entries'] != entries or result['requests'] != 16 or result['ruleHits'] != 16:
        raise ValueError('Incomplete domain provider or loopback traffic')
    # These are successive readings of the same process's lifetime maximum.
    if any(result[a] > result[b] for a, b in zip(PEAKS, PEAKS[1:])):
        raise ValueError('Process peak RSS decreased during the measurement')
    within = result['peakRssBytes'] <= BUDGET
    if result['budgetBytes'] != BUDGET or row.get('withinBudget') is not within:
        raise ValueError('Inconsistent process memory budget')
    result['withinBudget'] = within
    if 'memoryPressureVerified' in row:
        if row['memoryPressureVerified'] is not True:
            raise ValueError('Memory pressure check failed')
        result['memoryPressureVerified'] = True
    # Android can report a slightly higher currentRss than maxRss. Preserve
    # both measurements and apply the budget to the benchmark's maxRss only.
    for key in STAGES:
        stage = row.get(key)
        readings = {'rssBytes': number(stage, 'rssBytes')}
        if 'pssBytes' in stage:
            readings['pssBytes'] = number(stage, 'pssBytes')
        for field in ('RssAnonBytes', 'RssFileBytes', 'RssShmemBytes'):
            if field in stage:
                readings[field] = number(stage, field, minimum=0)
        result[key] = readings
    return result


def memory_record(text):
    def unique_fields(pairs):
        fields = dict(pairs)
        if len(fields) != len(pairs):
            raise ValueError('Duplicate benchmark field')
        return fields

    def invalid_constant(_):
        raise ValueError('Invalid numeric constant in benchmark record')

    try:
        record = json.loads(text, object_pairs_hook=unique_fields, parse_constant=invalid_constant)
    except (ValueError, RecursionError):
        raise ValueError('Invalid or truncated benchmark record') from None
    if not isinstance(record, dict):
        raise ValueError('Invalid benchmark record')
    return record


def from_log(text, entries):
    # The app can exit before am start returns. Correlate the short-lived
    # process using its launch record, without relying on a later pidof call.
    pid = renderer = stages = result = None
    for line in text.splitlines():
        match = LOG_LINE.match(line)
        if not match:
            continue
        source, tag, message = match.groups()
        if tag == 'ActivityManager':
            start = START.match(message)
            if start:
                if pid is not None:
                    raise ValueError('Multiple benchmark processes started in one measurement')
                pid = start[1]
            continue
        if source != pid:
            continue
        if message.startswith(('ARCADIA_MEMORY failed', 'ARCADIA_BENCHMARK failed')):
            raise ValueError('The isolated rule benchmark reported a failure')
        backend = re.search(r'Using the Impeller rendering backend \((OpenGLES|Vulkan)\)', message)
        if backend:
            renderer = backend[1]
        if message.startswith('ARCADIA_MEMORY_STAGES '):
            if stages is not None or result is not None:
                raise ValueError('Unexpected memory stages for this launch')
            stages = memory_record(message.removeprefix('ARCADIA_MEMORY_STAGES '))
            if set(stages) != set(STAGES):
                raise ValueError('Incomplete memory stages')
        elif message.startswith('ARCADIA_MEMORY '):
            if result is not None:
                raise ValueError('Multiple memory samples for one launch')
            row = memory_record(message.removeprefix('ARCADIA_MEMORY '))
            if stages is not None:
                if stages.keys() & row.keys():
                    raise ValueError('Duplicate memory stages')
                row.update(stages)
            result = sample(row, entries)
    if result is not None and renderer:
        result['renderer'] = renderer
    return result


def cold_run(adb, entries):
    run([*adb, 'shell', 'am', 'force-stop', PACKAGE])
    stamp = run([*adb, 'shell', 'date', '+%s.%3N']).stdout.strip()
    if not re.fullmatch(r'\d+\.\d{3}', stamp):
        raise RuntimeError('Cannot read device clock')
    launch = run([*adb, 'shell', 'am', 'start', '-W', '-n', COMPONENT]).stdout
    total = re.search(r'^TotalTime:\s*(\d+)$', launch, re.M)
    if not total or int(total[1]) <= 0 or 'Status: ok' not in launch or 'LaunchState: COLD' not in launch:
        raise RuntimeError('Expected a successful cold start')
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        log = run([*adb, 'logcat', '-d', '-T', stamp, '-v', 'threadtime', '-s',
                   'ActivityManager:I', 'flutter:I'], check=False, timeout=15)
        if log.returncode:
            raise RuntimeError('Unable to read Android benchmark logs')
        row = from_log(log.stdout, entries)
        if row is not None:
            return {'coldLaunchMs': int(total[1]), **row}
        time.sleep(1)
    raise TimeoutError('Missing benchmark launch or memory record in logcat')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--apk', required=True, type=Path, help='Installed .memorybench APK')
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--rounds', default=3, type=int, choices=range(1, 11))
    parser.add_argument('--entries', type=int, default=150001, help='DOMAIN_COUNT plus the final loopback rule')
    args = parser.parse_args()
    if args.entries < 1 or args.output.resolve() == args.apk.resolve():
        parser.error('Expected a positive entry count and a separate output file')
    adb = ['adb', '-s', args.serial]
    digest = verify_apk(adb, PACKAGE, args.apk)
    rows = [cold_run(adb, args.entries) for _ in range(args.rounds)]
    if verify_apk(adb, PACKAGE, args.apk) != digest:
        raise RuntimeError('The benchmark APK changed during measurement')
    report = {'utc': datetime.now(timezone.utc).isoformat(), 'apkSha256': digest, 'runs': rows}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + '\n', encoding='utf8')
    print('Median provider preparation (ms)', statistics.median(row['providerMicros'] for row in rows) / 1000)
    print('Peak RSS by run (bytes)', [row['peakRssBytes'] for row in rows])
    print('Runs over budget', sum(not row['withinBudget'] for row in rows))


if __name__ == '__main__':
    main()
