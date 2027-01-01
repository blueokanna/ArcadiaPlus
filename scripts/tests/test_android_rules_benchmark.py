import json
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import benchmark_android_rules as bench


STAMP = '01-01 06:00:00.234 '
START = STAMP + '  710   717 I ActivityManager: Start proc 2213:' + bench.PACKAGE + '/u0a112 for activity\n'
FLUTTER = STAMP + ' 2213  2220 I flutter : '


def measurement():
    row = {key: 290_000_000 for key in bench.PEAKS}
    row.update(entries=150001, requests=16, ruleHits=16, providerMicros=450000,
               coreHeapBytes=2600000, budgetBytes=bench.BUDGET, withinBudget=True)
    for key in bench.STAGES:
        row[key] = {'rssBytes': 271000000, 'pssBytes': 133000000, 'RssShmemBytes': 0}
    return row


class AndroidRuleBenchmarkTest(unittest.TestCase):
    def test_split_records_join_on_the_same_process_with_summary_last(self):
        main = measurement()
        stages = {stage: main.pop(stage) for stage in bench.STAGES}
        first = FLUTTER + 'ARCADIA_MEMORY_STAGES ' + json.dumps(stages) + '\n'
        last = FLUTTER + 'ARCADIA_MEMORY ' + json.dumps(main) + '\n'
        self.assertIsNone(bench.from_log(START + first, 150001))
        self.assertEqual(bench.from_log(START + first + last, 150001), measurement())
        for invalid in (first * 2 + last, last + first, first.replace('2213', '2203') + last,
                        first + FLUTTER + 'ARCADIA_MEMORY ' + json.dumps(measurement()),
                        first.replace('runningMemory', 'extra') + last, first[:110] + '\n' + last):
            with self.assertRaises(ValueError):
                bench.from_log(START + invalid, 150001)

    def test_associates_only_the_new_isolated_process_and_discards_other_fields(self):
        row = measurement()
        row['private'] = row['runningMemory']['path'] = 'private value'
        del row['providerMemory']['pssBytes']
        record = FLUTTER + 'ARCADIA_MEMORY ' + json.dumps(row) + '\n'
        text = (record + START.replace('.memorybench', '') + START +
                FLUTTER.replace('2213', '12213') + 'ARCADIA_MEMORY failed\n' +
                FLUTTER + 'Using the Impeller rendering backend (Vulkan).\n' + record)
        result = bench.from_log(text, 150001)
        self.assertEqual(result['renderer'], 'Vulkan')
        self.assertEqual(result['runningMemory']['RssShmemBytes'], 0)
        self.assertNotIn('pssBytes', result['providerMemory'])
        self.assertNotIn('private', str(result))
        self.assertNotIn('2213', str(result))

    def test_mixed_or_incomplete_records_cannot_pass(self):
        record = FLUTTER + 'ARCADIA_MEMORY ' + json.dumps(measurement()) + '\n'
        for text in (record, START, START.replace('.memorybench', '.memorybench.other') + record,
                     START + record.replace('2213', '213'), FLUTTER + START + record):
            self.assertIsNone(bench.from_log(text, 150001))
        for text in (START + START + record, START + record * 2,
                     START + FLUTTER + 'ARCADIA_MEMORY {"private":',
                     START + FLUTTER + 'ARCADIA_MEMORY failed at peak private',
                     START + FLUTTER + 'ARCADIA_BENCHMARK failed: private'):
            with self.assertRaises(ValueError) as error:
                bench.from_log(text, 150001)
            self.assertNotIn('private', str(error.exception))

    def test_only_complete_traffic_and_consistent_counters_are_accepted(self):
        for key, value in [('entries', 150000), ('ruleHits', 15), ('requests', 17), ('providerMicros', True),
                           ('peakRssBytes', -10), ('withinBudget', 1), ('budgetBytes', 299999999),
                           ('runningMemory', {}), ('dashboardMemory', {'rssBytes': 123, 'pssBytes': '1'}),
                           ('memoryPressureVerified', False)]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                bench.sample({**measurement(), key: value}, 150001)
        row = measurement()
        row.update(peakRssBytes=bench.BUDGET, memoryPressureVerified=True)
        self.assertTrue(bench.sample(row, 150001)['memoryPressureVerified'])
        row['peakRssBytes'] += 1
        with self.assertRaises(ValueError):
            bench.sample(row, 150001)
        row['withinBudget'] = False
        self.assertFalse(bench.sample(row, 150001)['withinBudget'])

    def test_malformed_or_duplicate_json_fields_are_rejected_without_echoing_them(self):
        text = json.dumps(measurement())
        for record in (text.replace('"requests": 16', '"requests": 0, "requests": 16'),
                       text.replace('"rssBytes":', '"rssBytes": 0, "rssBytes":', 1),
                       *('{' + '"private": ' + value + ', ' + text[1:]
                         for value in ('NaN', 'Infinity', '-Infinity', '[' * 2000))):
            with self.assertRaisesRegex(ValueError, '^Invalid or truncated benchmark record$'):
                bench.from_log(START + FLUTTER + 'ARCADIA_MEMORY ' + record, 150001)

    def test_successive_lifetime_peaks_cannot_decrease(self):
        row = measurement()
        row['noticePeakBytes'] -= 1000
        row['firstDashboardPeakBytes'] -= 500
        row['dashboardMemory']['rssBytes'] = row['dashboardPeakBytes']
        self.assertEqual(bench.sample(row, 150001), row)
        for field in bench.PEAKS[:-1]:
            with self.subTest(field=field), self.assertRaisesRegex(ValueError, 'decreased'):
                bench.sample({**row, field: row['peakRssBytes'] + 1}, 150001)

    def test_separately_sampled_rss_can_exceed_the_recorded_peak(self):
        # PLK110 returned these two independent readings in one Release run.
        row = measurement()
        row.update(peakRssBytes=334_794_752, withinBudget=False)
        row['stoppedMemory']['rssBytes'] = 335_589_376
        self.assertEqual(bench.sample(row, 150001), row)

    def test_cold_run_preserves_existing_installation_and_device_log(self):
        adb = ['adb', '-s', 'test']
        outputs = ['', '1780000000.123', 'Status: ok\nLaunchState: COLD\nTotalTime: 1200\n',
                   START + FLUTTER + 'ARCADIA_MEMORY ' + json.dumps(measurement())]
        with patch.object(bench, 'run', side_effect=[SimpleNamespace(stdout=s, returncode=0) for s in outputs]) as run:
            row = bench.cold_run(adb, 150001)
        self.assertEqual(row['coldLaunchMs'], 1200)
        commands = [call.args[0][len(adb):] for call in run.call_args_list]
        self.assertEqual(commands[0], ['shell', 'am', 'force-stop', bench.PACKAGE])
        self.assertEqual(commands[2][-1], bench.COMPONENT)
        self.assertEqual(commands[3][:4], ['logcat', '-d', '-T', outputs[1]])
        self.assertFalse(any('clear' in cmd or '-c' in cmd for cmd in commands))

    def test_warm_launch_aborts_before_log_read(self):
        replies = ['', '1780000000.123', 'Status: ok\nLaunchState: WARM\nTotalTime: 40']
        with patch.object(bench, 'run', side_effect=[SimpleNamespace(stdout=s) for s in replies]), \
                self.assertRaisesRegex(RuntimeError, 'cold start'):
            bench.cold_run(['adb'], 150001)
