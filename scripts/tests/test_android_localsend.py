import hashlib
import json
from pathlib import Path
from subprocess import CompletedProcess
import sys
import tempfile
import unittest
from unittest.mock import patch

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import verify_android_localsend as transfer


LEFT = ['adb', '-s', 'one']
RIGHT = ['adb', '-s', 'two']
NAME = 'Corduit' + 'a' * 24 + '.bin'
PATHS = transfer.destinations(NAME)
WIFI = 'network{23} ni{WIFI CONNECTED}'
VPN = 'network{24} ni{VPN CONNECTED extra: VPN:com.blueokanna.arcadiaplus}'


def response(text='', status=0, error=''):
    return CompletedProcess([], status, stdout=text, stderr=error)


class AndroidLocalSend(unittest.TestCase):
    def test_recorded_emulator_sessions_match_the_repacked_apk(self):
        folder = Path(__file__).resolve().parents[2] / 'docs/benchmarks'
        path = '2026-12-30-android-api35-{}-0.5.2-hot19.json'
        report = json.loads((folder / path.format('localsend')).read_bytes())
        for session in ('corduit', 'strict'):
            apk = json.loads((folder / path.format(session)).read_bytes())
            self.assertEqual(report['apk_sha256'], apk['apk_sha256'])
        self.assertEqual((report['emulators'], report['api'], report['abi'], report['localsend']),
                         (2, 35, 'x86_64', '1.19.1'))
        self.assertEqual((report['interface'], report['discovery'], report['port']), ('wlan0', '224.0.0.167', 53317))
        self.assertEqual(report['read_block'], transfer.READ_BLOCK)
        self.assertEqual([s['mode'] for s in report['sessions']], ['control', 'normal', 'strict'])
        digests = set()
        for session in report['sessions']:
            mode = session['mode']
            self.assertTrue(session['vpn_released'] and session['counters_removed'])
            self.assertFalse(session['adb_reverse'])
            self.assertRegex(session['record_sha256'], r'^[0-9a-f]{64}$')
            self.assertTrue(session['record'].endswith(f'-{mode}.txt'))
            if mode == 'control':
                self.assertIsNone(session['network'])
                self.assertIsNone(session['settings'])
            else:
                self.assertTrue(session['network'].isdecimal())
                self.assertEqual(session['settings'], dict(allowLan='false', interceptDns='true',
                                                          protectDns='true' if mode == 'strict' else 'false'))
            self.assertEqual([t['direction'] for t in session['transfers']], ['out', 'in'])
            for item in session['transfers']:
                self.assertTrue(item['by_alias'] and item['filename_checked'])
                self.assertEqual(item['bytes'], transfer.SIZE)
                self.assertEqual(item['ip_version'], 4)
                self.assertGreaterEqual(min(item['sender_tcp_bytes'], item['receiver_tcp_bytes']), transfer.SIZE)
                self.assertGreater(min(item['sender_multicast_packets'], item['receiver_multicast_packets']), 0)
                self.assertRegex(item['sha256'], r'^[0-9a-f]{64}$')
                self.assertEqual(item['receiver_sha256'], item['sha256'])
                digests.add(item['sha256'])
        self.assertEqual(len(digests), 6)

    def test_both_devices_must_have_distinct_addresses_and_only_one_vpn(self):
        def snapshot(left=WIFI + '\n' + VPN, right=WIFI, address='10.0.2.17'):
            data = ['', '', left, right, 'inet 10.0.2.16/24 scope global', f'inet {address}/24 scope global']
            with patch.object(transfer, 'run', side_effect=map(response, data)):
                return transfer.snapshot(LEFT, RIGHT)

        self.assertEqual(snapshot()[0], '24')
        for options in ({'left': WIFI}, {'right': WIFI + '\n' + VPN}, {'address': '10.0.2.16'}, {'right': ''}):
            with self.subTest(options=options), self.assertRaises(RuntimeError):
                snapshot(**options)
        with patch.object(transfer, 'run', return_value=response('tcp:53317 tcp:53317')):
            with self.assertRaisesRegex(RuntimeError, 'reverse'):
                transfer.snapshot(LEFT, RIGHT)

    def test_only_the_sender_receives_the_random_challenge_from_adb(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(transfer, 'run') as run:
            source = Path(folder) / NAME
            def adb(args):
                if args[4] == 'sha256sum':
                    return response(hashlib.sha256(source.read_bytes()).hexdigest())
                return response()

            run.side_effect = adb
            digest = transfer.stage(LEFT, RIGHT, source)
            self.assertEqual(source.stat().st_size, transfer.SIZE)
            self.assertEqual(hashlib.sha256(source.read_bytes()).hexdigest(), digest)
            commands = [call.args[0] for call in run.call_args_list]
            self.assertEqual([cmd for cmd in commands if 'push' in cmd], [LEFT + ['push', source, PATHS[0]]])
            self.assertEqual([cmd for cmd in commands if cmd[:3] == RIGHT],
                             [RIGHT + ['shell', 'test', '!', '-e', name] for name in PATHS])
        for name in ('../../file', 'Corduit;id.bin', NAME + ' ', NAME + '\n'):
            with self.assertRaises(ValueError):
                transfer.destinations(name)

    def test_receipt_verifies_length_hash_and_bounded_binary_readback(self):
        data = bytes(range(256)) * 4096 + b'\0\r\n'
        digest = hashlib.sha256(data).hexdigest()
        with tempfile.TemporaryDirectory() as folder, patch.object(transfer, 'run') as run, \
                patch.object(transfer.subprocess, 'check_output') as read:
            source = Path(folder) / NAME
            source.write_bytes(data)
            for remote in PATHS:
                stat = response(f'{transfer.SIZE}:{remote}\n', 1, 'stat: missing: No such file or directory')
                for received in (data, data[:-1], data + b'x', b'x' + data[1:]):
                    run.side_effect = [stat, response(digest)]
                    read.reset_mock()
                    read.side_effect = (received[start:start + transfer.READ_BLOCK]
                                        for start in range(0, len(received), transfer.READ_BLOCK))
                    if received == data:
                        self.assertEqual(transfer.verify_receipt(RIGHT, source, digest, 1), digest)
                        self.assertEqual(read.call_count, 65)
                    else:
                        with self.assertRaisesRegex(RuntimeError, 'readback'):
                            transfer.verify_receipt(RIGHT, source, digest, 1)
                    for index, call in enumerate(read.call_args_list):
                        self.assertEqual(call.args[0], RIGHT + ['exec-out', 'dd', f'if={remote}', 'bs=16384',
                                                               f'skip={index}', 'count=1', 'status=none'])
                        self.assertTrue(0 < call.kwargs['timeout'] <= 1)
                run.side_effect = [stat, response('0' * 64)]
                with self.assertRaisesRegex(RuntimeError, 'SHA-256'):
                    transfer.verify_receipt(RIGHT, source, digest, 1)

    def test_readback_does_not_restart_the_deadline_or_trust_a_changed_source(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(transfer.subprocess, 'check_output') as read:
            source = Path(folder) / NAME
            data = b'z' * transfer.SIZE
            source.write_bytes(data)
            read.return_value = data[:transfer.READ_BLOCK]
            with patch.object(transfer.time, 'monotonic', side_effect=[1, 2]), self.assertRaises(TimeoutError):
                transfer.compare_receipt(RIGHT, PATHS[0], source, '0' * 64, 2)
            self.assertEqual(read.call_count, 1)
            read.side_effect = (data[start:start + transfer.READ_BLOCK] for start in range(0, len(data), transfer.READ_BLOCK))
            with self.assertRaisesRegex(RuntimeError, 'changed'):
                transfer.compare_receipt(RIGHT, PATHS[0], source, '0' * 64, transfer.time.monotonic() + 5)

    def test_disconnection_or_ambiguous_file_cannot_pass(self):
        for stat in (response('', 1, 'device offline'), response(f'{transfer.SIZE + 1}:{PATHS[0]}'),
                     response('\n'.join(f'{transfer.SIZE}:{name}' for name in PATHS))):
            with patch.object(transfer, 'run', return_value=stat), self.assertRaises(RuntimeError):
                transfer.verify_receipt(RIGHT, Path(NAME), '0' * 64, 1)

    def test_change_between_wifi_snapshots_rejects_the_run(self):
        report = {'transfers': [], 'passed': False}
        with patch.object(transfer, 'snapshot', side_effect=[('1', ()), ('1', ()), ('2', ())]), \
                patch.object(transfer, 'verify_apk', return_value='apk'), \
                patch.object(transfer, 'device_info', return_value={}), \
                patch.object(transfer, 'stage', return_value='sender'), \
                patch.object(transfer, 'verify_receipt', return_value='sender'), patch('builtins.print'):
            with self.assertRaisesRegex(RuntimeError, 'changed during transfer'):
                transfer.verify(LEFT, RIGHT, Path('app.apk'), 30, report)
        self.assertFalse(report['passed'])
        self.assertEqual(len(report['transfers']), 1)
