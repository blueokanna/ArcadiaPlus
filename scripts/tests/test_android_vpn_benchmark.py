import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock, patch

with patch.object(sys, "path", [str(Path(__file__).resolve().parents[1]), *sys.path]):
    import benchmark_android_vpn as bench


class AndroidVpnBenchmarkTest(unittest.TestCase):
    def test_controls_filter_foreign_windows_and_disabled_buttons(self):
        xml = f'''<hierarchy>
          <node package="{bench.PACKAGE}" content-desc="CheckIP" enabled="false"/>
          <node package="{bench.PACKAGE}" text="启动服务" enabled="true" bounds="[5,10][25,50]"/>
          <node package="{bench.PACKAGE}" text="Stop Service" enabled="false" bounds="[1,1][9,9]"/>
          <node package="{bench.PACKAGE}" text="IPv4  192.0.2.1" enabled="true"/>
          <node package="other.app" text="Stop Service" enabled="true" bounds="[1,1][9,9]"/>
        </hierarchy>UI hierarchy dumped to: /dev/tty'''
        self.assertEqual(bench.controls(xml), {"start": (15, 30), "CheckIP": None, "address": None})
        self.assertEqual(bench.controls(""), {})

    def test_address_label_matches_the_dashboard_formats(self):
        for label in ("192.0.2.30", "2001:db8::2", "IPv4  192.0.2.30", "IPv6  2001:db8::2", "IPv6  2001:db8:123…abcd"):
            self.assertTrue(bench.address_label(label), label)
        for label in ("IPv4  999.2.3.4", "IPv6  …", "IPv6  deadbeef", "IPv4  ::1", "IPv4  —"):
            self.assertFalse(bench.address_label(label), label)

    def test_merged_status_does_not_turn_profile_text_into_a_tap_target(self):
        xml = f'''<hierarchy><node package="{bench.PACKAGE}" enabled="true" bounds="[33,242][1047,792]"
            content-desc="Corduit engine&#10;Stopped&#10;Start Service&#10;Core heap&#10;0.1 MB"/></hierarchy>'''
        self.assertEqual(bench.controls(xml), {"stopped": None})
        self.assertEqual(bench.controls(xml.replace("Corduit engine&#10;Stopped", "Corduit 内核&#10;运行中")),
                         {"running": None})

    def test_wire_observation_requires_address_and_source_together(self):
        with patch.object(bench, "require_wire_emulator"):
            dashboard = bench.Dashboard("emulator-5554")
        for view in ({}, {"CheckIP": None}, {"address": None}):
            with self.subTest(view=view), patch.object(bench.time, "monotonic", side_effect=[0, 0, 29]), \
                    patch.object(bench, "run"), patch.object(bench, "controls", return_value=view), \
                    self.assertRaisesRegex(RuntimeError, "address"):
                dashboard.wait("address")

    def test_read_resident_memory_from_the_same_snapshot(self):
        self.assertEqual(bench.memory_kib("VmHWM:\t231988 kB\nVmRSS: 231024 kB"),
                         {"VmHWM": 231988, "VmRSS": 231024})
        for invalid in ("VmRSS: 12 kB", "VmHWM: 24 kB\nVmRSS: 26 kB", "VmHWM: 24 kB\nVmRSS: 0 kB",
                        "VmRSS: 12 kB\nVmHWM: 24 kB\nVmRSS: 16 kB", "VmRSS:\n12 kB\nVmHWM: 24 kB"):
            with self.subTest(invalid=invalid), self.assertRaises(RuntimeError):
                bench.memory_kib(invalid)

    def test_process_peak_keeps_the_highest_stage_and_uses_decimal_budget(self):
        sample = {"dashboard_kib": {"VmHWM": 210000}, "connected_kib": {"VmHWM": 292969},
                  "disconnected_kib": {"VmHWM": 292968}}
        self.assertEqual(bench.peak_rss_bytes(sample), 300000256)
        self.assertGreater(bench.peak_rss_bytes(sample), bench.PROCESS_BUDGET_BYTES)
        sample["connected_kib"]["VmHWM"] = 290000
        self.assertLess(bench.peak_rss_bytes(sample), bench.PROCESS_BUDGET_BYTES)
        del sample["connected_kib"]
        with self.assertRaises(KeyError):
            bench.peak_rss_bytes(sample)

    def test_dashboard_source_distinguishes_fallback_from_timeout(self):
        with patch.object(bench, "require_wire_emulator"):
            dashboard = bench.Dashboard("emulator-5554")
        for view, expected in [({"address", "IPQuery"}, "IPQuery"),
                               ({"address", "CheckIP"}, "CheckIP"),
                               ({"address", "CheckIP", "IPQuery"}, None),
                               ({"address"}, None), ({"CheckIP"}, None)]:
            with self.subTest(view=view), patch.object(bench.time, "monotonic", side_effect=[0, 0, 29]), \
                    patch.object(bench, "run"), patch.object(bench, "controls", return_value=view):
                self.assertEqual(dashboard.wait("source", required=False), expected)

    def test_trim_run_keeps_hidden_peak_and_checks_network_across_resume(self):
        with patch.object(bench, 'require_wire_emulator'), patch.object(bench.time, 'sleep'):
            dashboard = bench.Dashboard('emulator-5554')
            dashboard.shell = Mock(side_effect=[
                '', 'Status: ok\nLaunchState: COLD\nTotalTime: 912', '123', '', '', '',
                'mCurrentFocus=Window{d0 u0 ' + bench.PACKAGE + '/.MainActivity}',
                'mCurrentFocus=Window{d1 u0 com.android.launcher/.Launcher}', '',
            ])
            dashboard.wait = Mock(return_value=None)
            dashboard.require_no_root_capture = Mock()
            dashboard.network = Mock(side_effect=[None, None, '50', '50', '50', '50', None, None])
            dashboard.sample = Mock(side_effect=[{'VmHWM': high, 'VmRSS': high - 10}
                                                 for high in (100, 120, 180, 165, 150)])
            result = dashboard.measure(False, trim_memory=True)
            self.assertEqual(result['peak_rss_bytes'], 180 * 1024)
            self.assertEqual(result['hidden_kib']['VmRSS'], 170)
            self.assertEqual(result['resumed_kib']['VmRSS'], 155)
            self.assertEqual([c.args for c in dashboard.sample.call_args_list], [('123',)] * 5)
            self.assertEqual([c.args[3] for c in dashboard.shell.call_args_list
                              if c.args[:3] == ('am', 'send-trim-memory', bench.PACKAGE)],
                             ['RUNNING_LOW', 'RUNNING_CRITICAL'])

    def test_trim_rejects_vpn_replacement_before_or_after_resume(self):
        with patch.object(bench, 'require_wire_emulator'), patch.object(bench.time, 'sleep'):
            dashboard = bench.Dashboard('emulator-5554')
            dashboard.shell = Mock(return_value='mCurrentFocus=Window{d1 u0 com.android.launcher/.Launcher}')
            dashboard.sample = Mock()
            dashboard.wait = Mock()
            for networks in [['51'], ['50', '51']]:
                dashboard.network = Mock(side_effect=networks)
                with self.subTest(networks=networks), self.assertRaisesRegex(RuntimeError, 'VPN changed'):
                    dashboard.check_hidden_vpn('123', '50')

    def test_smaps_accounts_for_direct_and_named_library_mappings(self):
        with tempfile.TemporaryDirectory() as folder:
            apk = Path(folder) / 'example.apk'
            name = 'lib/x86_64/librust_lib_arcadiaplus.so'
            info = zipfile.ZipInfo(name)
            info.extra = b'\x01\x02\x04\x00test'
            with zipfile.ZipFile(apk, 'w') as archive:
                archive.writestr(info, b'X' * 8192)
                archive.writestr('lib/x86_64/libapp.so', b'A', compress_type=zipfile.ZIP_DEFLATED)
            offsets = bench.library_offsets(apk)
            start = apk.read_bytes().index(b'X' * 8192)
            self.assertEqual(offsets, [(start, start + 8192, 'librust_lib_arcadiaplus.so')])
        installed = '/data/app/unique-id/base.apk'
        block = ('abcd-ffff r-xp {offset:08x} 00:00 1    {path}\n'
                 'Rss: 12 kB\nPss: 8 kB\nPrivate_Clean: 4 kB\nPrivate_Dirty: 0 kB\n'
                 'Shared_Clean: 4 kB\nShared_Dirty: 4 kB\nAnonymous: 0 kB\n')
        text = ''.join(block.format(offset=offset, path=path) for offset, path in (
            (start + 4096, installed), (start + 8192, installed),
            (0, installed + '!/lib/x86_64/libflutter.so'), (0, '[heap]')))
        result = bench.mapped_memory(text, installed, offsets)
        self.assertEqual(result['fields_kib']['Rss'], 48)
        self.assertEqual(result['fields_kib']['Pss'], 32)
        self.assertEqual(result['mapped_rss_kib'], {'librust_lib_arcadiaplus.so': 12, 'other_apk': 12,
                                                   'libflutter.so': 12, 'native_heap': 12})
        self.assertEqual(sum(result['mapped_private_kib'].values()), 16)
        self.assertEqual(result['mapped_private_kib']['librust_lib_arcadiaplus.so'], 4)
        self.assertNotIn('unique-id', str(result))
        for broken in ('', text[:-20], text.replace('Rss: 12', 'Rss: 15'), text.replace('r-xp', '????')):
            with self.assertRaisesRegex(RuntimeError, 'mapping'):
                bench.mapped_memory(broken, installed, offsets)

    def test_smaps_groups_only_recognized_labels_without_recording_paths(self):
        cases = {'native_heap': ['[anon:scudo:primary]', '[anon:libc_malloc]', '[heap]'],
                 'thread_stack': ['[anon:stack_and_tls:19329]', '[stack]'],
                 'dalvik': ['[anon:dalvik-main space]', '/memfd:dalvik-jit-code-cache (deleted)'],
                 'system_files': ['/system/lib64/libart.so', '/apex/com.android.art/javalib/core.jar'],
                 'other_anonymous': ['', '[anon:unknown]'],
                 'other': ['/data/local/another-app/libflutter.so', '/data/private/profile-name']}
        for group, paths in cases.items():
            for path in paths:
                with self.subTest(path=path):
                    self.assertEqual(bench.mapping_group(path, 0, '/data/app/example/base.apk', []), group)

    def test_smaps_rejects_process_exit_during_read(self):
        with patch.object(bench, 'require_wire_emulator'):
            dashboard = bench.Dashboard('emulator-5554')
        dashboard.shell = Mock(side_effect=['122', 'snapshot', '456'])
        with patch.object(bench, 'installed_apk_path'), self.assertRaisesRegex(RuntimeError, 'changed'):
            dashboard.mappings('122', Path('app.apk'))

    def test_real_device_rejected_before_shell_command(self):
        with patch.object(bench, "run") as run, self.assertRaisesRegex(RuntimeError, "userdebug"):
            bench.Dashboard("phone")
        run.assert_not_called()

    def test_existing_vpn_or_root_session_blocks_force_stop(self):
        with patch.object(bench, "require_wire_emulator"):
            dashboard = bench.Dashboard("emulator-5554")
        idle = "Current Networks:"
        clean = "-P OUTPUT ACCEPT"
        for replies in ([""], [idle + " VPN CONNECTED"], [idle, "-P OUTPUT ACCEPT\n-N ARCPLUS_10456"],
                        [idle, clean, clean, clean + "\n-N AP_DNS_10456"],
                        [idle, "-P OUTPUT ACCEPT\n-N AP_DNS_SRC_10456"], [idle, ""],
                        [idle, clean, clean + "\n-N AP_COUNT_aabbcc"],
                        [idle, clean, clean, clean + "\n-A OUTPUT -j AP_COUNT_aabbcc"]):
            dashboard.shell = Mock(side_effect=replies)
            with self.subTest(replies=replies), self.assertRaises(RuntimeError):
                dashboard.measure(False)
            self.assertFalse(any("force-stop" in call.args for call in dashboard.shell.call_args_list))

    def test_process_change_aborts_before_reading_memory(self):
        with patch.object(bench, "require_wire_emulator"):
            dashboard = bench.Dashboard("emulator-5554")
        dashboard.shell = Mock(return_value="123")
        with self.assertRaisesRegex(RuntimeError, "process changed"):
            dashboard.sample("456")
        dashboard.shell.assert_called_once_with("pidof", bench.PACKAGE)

    def test_last_sample_rejects_a_process_restart_during_status_read(self):
        with patch.object(bench, 'require_wire_emulator'):
            dashboard = bench.Dashboard('emulator-5554')
        dashboard.shell = Mock(side_effect=['123', 'VmHWM: 24 kB\nVmRSS: 20 kB', '456'])
        with self.assertRaisesRegex(RuntimeError, 'changed while reading status'):
            dashboard.sample('123')

    def test_optional_mappings_follow_all_three_samples_and_verify_disconnection(self):
        apk = Path('release.apk')
        for profile in [None, apk]:
            with self.subTest(profile=profile), patch.object(bench, 'require_wire_emulator'), \
                    patch.object(bench.time, 'sleep') as sleep:
                dashboard = bench.Dashboard('emulator-5554')
                dashboard.shell = Mock(side_effect=['', 'Status: ok\nLaunchState: COLD\nTotalTime: 850', '123'])
                dashboard.network = Mock(side_effect=[None, None, '50', '50', None, None])
                dashboard.require_no_root_capture = Mock()
                dashboard.wait = Mock(return_value='IPQuery')
                samples = [{'VmHWM': high, 'VmRSS': high - 10} for high in (100, 120, 110)]
                dashboard.sample = Mock(side_effect=samples)
                dashboard.mappings = Mock(side_effect=[1, 2, 3])
                result = dashboard.measure(False, smaps_apk=profile)
                self.assertEqual(result['vpn_network'], '50')
                self.assertEqual(result['peak_rss_bytes'], 120 * 1024)
                self.assertTrue(result['within_budget'])
                sleep.assert_called_once_with(2)
                for i, stage in enumerate(['dashboard', 'connected', 'disconnected']):
                    self.assertEqual(result[f'{stage}_kib'], samples[i])
                    self.assertEqual(result.get(f'{stage}_smaps'), (i + 1) if profile else None)
                self.assertEqual(dashboard.mappings.call_count, 3 if profile else 0)
                if profile:
                    dashboard.mappings.assert_called_with('123', apk)
                self.assertEqual([call.args[0] for call in dashboard.network.call_args_list],
                                 [False, False, True, True, False, False])
                self.assertEqual(dashboard.require_no_root_capture.call_count, 2)


if __name__ == "__main__":
    unittest.main()
