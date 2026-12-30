import hashlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile


with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[2]), *sys.path]):
    from scripts import verify_ohos_hap as hap
    from scripts.mobile_version import project_version, version_info


class HapVerificationTest(unittest.TestCase):
    def setUp(self):
        version, _, code = project_version()
        self.app = dict(bundleName='com.blueokanna.arcadiaplus', versionName=version, versionCode=code)
        self.extension = dict(name='ArcadiaPlusVpnAbility', type='vpn', exported=False)
        elf = bytearray(64)
        elf[:7] = b'\x7fELF\x02\x01\x01'
        elf[16:20] = b'\x03\0\xb7\0'
        commands = b' speed-tags speed-prepare speed-run speed-cancel'
        self.entries = {
            'ets/modules.abc': (hap.CHANNEL + b' DocumentViewPicker pickModule pickRules scanRules'
                                b' networkChanged netConnectionPropertiesChange getDefaultNet'
                                b' Previous VPN cleanup failed VPN worker stop failed measureSpeed' + commands),
            'resources/rawfile/flutter_assets/AssetManifest.bin': b'assets',
            'resources/rawfile/flutter_assets/assets/profile-js.wasm': b'\x00asm\x01\x00\x00\x00',
            'resources/rawfile/flutter_assets/assets/QuickJS-LICENSE.txt': b'MIT',
            hap.ABI + 'libapp.so': (elf + hap.CHANNEL + b' pickModule WebDAV pickRules scanRules'
                                    b' /age-key /sniffer-settings qx-filter' + commands),
            hap.ABI + 'libflutter.so': elf,
            hap.ABI + hap.BRIDGE: elf + hap.SYSTEM_CA_DIRECTORY,
            hap.ABI + 'libarcadia_core.so': elf + hap.SYSTEM_CA_DIRECTORY + b' networkChanged measureSpeed speed-run',
        }

    def package(self):
        data = io.BytesIO()
        with ZipFile(data, 'w') as archive:
            manifest = dict(app=self.app, module=dict(extensionAbilities=[self.extension]))
            archive.writestr('module.json', json.dumps(manifest))
            for name, entry in self.entries.items():
                archive.writestr(name, entry)
        data.seek(0)
        return data

    def test_mobile_code_increases_when_the_build_counter_resets(self):
        self.assertEqual(version_info('version: 1.1.6\r\n'), ('1.1.6', 1, 101060001))
        self.assertLess(version_info('version: 1.1.5+9999')[2], version_info('version: 1.1.6+0')[2])
        for version in ('1.100.1', '1.0.100', '1.0.0+10000', '22.0.0', '1.2.3-beta', '1.2.3\nversion: 1.2.4'):
            with self.subTest(version=version), self.assertRaises(ValueError):
                version_info('version: ' + version)

    def test_rejects_flutter_build_counter_or_wrong_bundle_in_the_final_hap(self):
        for data in (dict(versionCode=project_version()[1]), dict(versionCode=str(self.app['versionCode'])),
                     dict(bundleName='com.example.other'), dict(versionName='stale')):
            with self.subTest(data=data), patch.dict(self.app, data), self.assertRaisesRegex(ValueError, 'versionCode'):
                hap.verify(self.package(), 'unused')

    def test_both_ends_of_the_document_channel_are_required(self):
        for name in ('ets/modules.abc', hap.ABI + 'libapp.so'):
            with self.subTest(name=name), patch.dict(self.entries, {
                name: self.entries[name].replace(hap.CHANNEL, b'wrong_channel')
            }):
                with self.assertRaisesRegex(ValueError, 'profile_documents'):
                    hap.verify(self.package(), 'unused')

    def test_old_observer_or_app_with_current_rust_exports_is_rejected(self):
        for name, marker in [('ets/modules.abc', b'networkChanged'),
                             ('ets/modules.abc', b'speed-prepare'),
                             ('ets/modules.abc', b'measureSpeed'),
                             (hap.ABI + 'libarcadia_core.so', b'measureSpeed'),
                             (hap.ABI + 'libarcadia_core.so', b'speed-run'),
                             (hap.ABI + hap.BRIDGE, b'/etc/security/certificates'),
                             (hap.ABI + 'libarcadia_core.so', b'/etc/security/certificates'),
                             (hap.ABI + 'libapp.so', b'speed-tags'),
                             (hap.ABI + 'libapp.so', b'speed-cancel'),
                             ('ets/modules.abc', b'getDefaultNet'),
                             ('ets/modules.abc', b'Previous VPN cleanup failed'),
                             ('ets/modules.abc', b'VPN worker stop failed'),
                             (hap.ABI + 'libarcadia_core.so', b'networkChanged'),
                             (hap.ABI + 'libapp.so', b'/sniffer-settings'),
                             (hap.ABI + 'libapp.so', b'/age-key'),
                             (hap.ABI + 'libapp.so', b'qx-filter')]:
            with self.subTest(name=name, marker=marker), patch.dict(self.entries, {
                name: self.entries[name].replace(marker, b'old')
            }), patch.object(hap, 'stripped_digest', return_value=1), patch.object(hap, 'check_exports'):
                with self.assertRaisesRegex(ValueError, marker.decode()):
                    hap.verify(self.package(), 'staged')

    def test_wasm_policy_must_be_packaged(self):
        path = 'resources/rawfile/flutter_assets/assets/profile-js.wasm'
        self.entries[path] = b'not a wasm guest'
        with self.assertRaisesRegex(ValueError, 'WASM'):
            hap.verify(self.package(), 'unused')

    def test_rejects_wrong_architecture_and_public_extension(self):
        self.extension['exported'] = True
        with self.assertRaisesRegex(ValueError, 'private VPN'):
            hap.verify(self.package(), 'unused')
        self.extension['exported'] = False
        self.entries[hap.ABI + 'libflutter.so'][18] = 62
        with self.assertRaisesRegex(ValueError, 'ARM64'):
            hap.verify(self.package(), 'unused')

    def test_checks_staged_code_and_both_sets_of_exports(self):
        with patch.object(hap, 'stripped_digest', side_effect=[1, 2, 3, 3]), \
                patch.object(hap, 'check_archive') as archive, \
                patch.object(hap, 'check_exports') as exports:
            with self.assertRaisesRegex(ValueError, 'differs'):
                hap.verify(self.package(), 'staged')
            exports.reset_mock()
            self.assertEqual(hap.verify(self.package(), 'staged'), (self.app, 3))
            self.assertEqual([call.args[1] for call in exports.call_args_list], [hap.FRB, hap.VPN])
            archive.assert_called_once_with(self.entries[hap.ABI + 'libarcadia_core.so'], hap.STATIC)

    def test_normalized_bridge_includes_data_and_leaves_inputs_unchanged(self):
        def strip(command, *, check):
            tool, flag, source, output = command
            self.assertTrue(check)
            self.assertEqual((tool, flag), ('llvm-objcopy', '--strip-all'))
            self.assertNotEqual(source, output)
            self.assertFalse(output.exists())
            output.write_bytes(source.read_bytes().removesuffix(b'debug'))

        with tempfile.TemporaryDirectory() as d, patch.object(hap, 'tool', return_value='llvm-objcopy'), \
                patch.object(hap.subprocess, 'run', side_effect=strip):
            folder = Path(d)
            source = folder / 'staged.so'
            data = bytes(self.entries[hap.ABI + hap.BRIDGE])
            for payload in (data, data + b'other constant', b''):
                source.write_bytes(payload + b'debug')
                if payload:
                    self.assertEqual(hap.stripped_digest(source, folder), hashlib.sha256(payload).digest())
                else:
                    with self.assertRaisesRegex(ValueError, 'ARM64'):
                        hap.stripped_digest(source, folder)
                self.assertEqual(source.read_bytes(), payload + b'debug')

    def test_vpn_archive_identifier_is_required_unique_and_current(self):
        with tempfile.TemporaryDirectory() as d:
            source = Path(d) / 'engine.a'
            source.write_bytes(b'current')
            marker = hap.ARCHIVE_ID + hashlib.sha256(b'current').hexdigest().encode() + b'\0'
            hap.check_archive(b'ELF' + marker, source)
            for invalid in [b'', marker[:-1], marker + marker]:
                with self.assertRaisesRegex(ValueError, 'VPN extension differs'):
                    hap.check_archive(invalid, source)
            source.write_bytes(b'newer')
            with self.assertRaisesRegex(ValueError, 'VPN extension differs'):
                hap.check_archive(marker, source)

    def test_symbol_names_must_match_exactly(self):
        with patch.object(hap, 'tool', return_value='llvm-nm'), \
                patch.object(hap.subprocess, 'check_output', return_value='000 T arcadia_ohos_start_old'):
            with self.assertRaisesRegex(ValueError, 'missing exports'):
                hap.check_exports(Path('core.so'), {'arcadia_ohos_start'})
