import hashlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile


spec = importlib.util.spec_from_file_location(
    'hap', Path(__file__).resolve().parents[1] / 'verify_ohos_hap.py'
)
hap = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hap)


class HapVerificationTest(unittest.TestCase):
    def setUp(self):
        self.extension = dict(name='ArcadiaPlusVpnAbility', type='vpn', exported=False)
        elf = bytearray(64)
        elf[:7] = b'\x7fELF\x02\x01\x01'
        elf[16:20] = b'\x03\0\xb7\0'
        self.entries = {
            'ets/modules.abc': (hap.CHANNEL + b' DocumentViewPicker pickModule pickRules scanRules'
                                b' networkChanged netConnectionPropertiesChange getDefaultNet'
                                b' Previous VPN cleanup failed VPN worker stop failed'),
            'resources/rawfile/flutter_assets/AssetManifest.bin': b'assets',
            'resources/rawfile/flutter_assets/assets/profile-js.wasm': b'\x00asm\x01\x00\x00\x00',
            'resources/rawfile/flutter_assets/assets/QuickJS-LICENSE.txt': b'MIT',
            hap.ABI + 'libapp.so': (elf + hap.CHANNEL + b' pickModule WebDAV pickRules scanRules'
                                    b' /age-key /sniffer-settings qx-filter'),
            hap.ABI + 'libflutter.so': elf,
            hap.ABI + hap.BRIDGE: elf,
            hap.ABI + 'libarcadia_core.so': elf + b'networkChanged',
        }

    def package(self):
        data = io.BytesIO()
        with ZipFile(data, 'w') as archive:
            manifest = dict(app={}, module=dict(extensionAbilities=[self.extension]))
            archive.writestr('module.json', json.dumps(manifest))
            for name, entry in self.entries.items():
                archive.writestr(name, entry)
        data.seek(0)
        return data

    def test_both_ends_of_the_document_channel_are_required(self):
        for name in ('ets/modules.abc', hap.ABI + 'libapp.so'):
            with self.subTest(name=name), patch.dict(self.entries, {
                name: self.entries[name].replace(hap.CHANNEL, b'wrong_channel')
            }):
                with self.assertRaisesRegex(ValueError, 'profile_documents'):
                    hap.verify(self.package(), 'unused')

    def test_old_observer_or_app_with_current_rust_exports_is_rejected(self):
        for name, marker in [('ets/modules.abc', b'networkChanged'),
                             ('ets/modules.abc', b'getDefaultNet'),
                             ('ets/modules.abc', b'Previous VPN cleanup failed'),
                             ('ets/modules.abc', b'VPN worker stop failed'),
                             (hap.ABI + 'libarcadia_core.so', b'networkChanged'),
                             (hap.ABI + 'libapp.so', b'/sniffer-settings'),
                             (hap.ABI + 'libapp.so', b'/age-key'),
                             (hap.ABI + 'libapp.so', b'qx-filter')]:
            with self.subTest(name=name, marker=marker), patch.dict(self.entries, {
                name: self.entries[name].replace(marker, b'old')
            }), patch.object(hap, 'text_digest', return_value=1), patch.object(hap, 'check_exports'):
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
        with patch.object(hap, 'text_digest', side_effect=[1, 2, 3, 3]), \
                patch.object(hap, 'check_archive') as archive, \
                patch.object(hap, 'check_exports') as exports:
            with self.assertRaisesRegex(ValueError, 'differs'):
                hap.verify(self.package(), 'staged')
            exports.reset_mock()
            self.assertEqual(hap.verify(self.package(), 'staged'), ({}, 3))
            self.assertEqual([call.args[1] for call in exports.call_args_list], [hap.FRB, hap.VPN])
            archive.assert_called_once_with(self.entries[hap.ABI + 'libarcadia_core.so'], hap.STATIC)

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
