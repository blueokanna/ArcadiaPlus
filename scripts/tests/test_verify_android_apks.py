import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

with patch.object(sys, 'path', [str(Path(__file__).resolve().parents[2]), *sys.path]):
    from scripts import verify_android_apks as apks


class AndroidApksTest(unittest.TestCase):
    def test_signer_identity_with_old_and_scheme_specific_build_tools(self):
        header = 'Number of signers: 1\n'
        digest = 'af' * 32
        certificate = f' certificate SHA-256 digest: {digest}\n'
        other = certificate.replace(digest, '12' * 32)
        for lines in ('Signer #1' + certificate, 'V2 Signer:' + certificate,
                      'V2 Signer:' + certificate + 'V3.1 Signer:' + certificate):
            self.assertEqual(apks.signing_certificate(header + lines + 'Source Stamp:' + other), digest)
        for report in ('Number of signers: 2\nSigner #1' + certificate,
                       header + 'V2 Signer:' + certificate + 'V3 Signer:' + other,
                       header + 'Source Stamp:' + certificate,
                       header + 'V2 Signer: public key SHA-256 digest: ' + digest):
            with self.assertRaises(ValueError):
                apks.signing_certificate(report)

    def test_rejects_abi_version_offsets_and_swapped_modes(self):
        version, revision, code = apks.version_info('version: 1.1.5+2\n')
        self.assertEqual((version, revision, code), ('1.1.5', 2, 101050002))
        package = "package: name='com.blueokanna.arcadiaplus' versionCode='101050002' versionName='1.1.5'\n"
        apks.verify_identity(package, 'release', version, code)
        apks.verify_identity(package + 'application-debuggable\n', 'debug', version, code)
        with self.assertRaises(ValueError):
            apks.verify_identity(package, 'debug', version, code)
        with self.assertRaises(ValueError):
            apks.verify_identity(package, 'release', version, code + 1000)

    def test_every_architecture_needs_the_flutter_runtime_and_release_aot(self):
        with ZipFile(io.BytesIO(), 'w') as archive:
            archive.writestr('lib/arm64-v8a/libflutter.so', b'runtime')
            archive.writestr('assets/flutter_assets/kernel_blob.bin', b'kernel')
            apks.verify_flutter(archive, {'arm64-v8a'}, 'debug')
            with self.assertRaisesRegex(ValueError, 'libapp.so'):
                apks.verify_flutter(archive, {'arm64-v8a'}, 'release')
            archive.writestr('lib/arm64-v8a/libapp.so', b'aot')
            apks.verify_flutter(archive, {'arm64-v8a'}, 'release')
            with self.assertRaisesRegex(ValueError, 'armeabi-v7a'):
                apks.verify_flutter(archive, {'arm64-v8a', 'armeabi-v7a'}, 'release')

    @patch.object(apks, 'build_tools', return_value=Path('tools'))
    def test_stable_signer_is_required_only_for_release(self, _tools):
        stable, development = 'af' * 32, '23' * 32
        modes = ('debug', 'release')
        with patch.object(apks, 'verify_apk', side_effect=[development] * 4 + [stable] * 4):
            apks.verify_set(modes, 'nm', release_certificate=stable.upper())
        for signer, invalid_mode in ((development, 'release'), (stable, 'debug')):
            with patch.object(apks, 'verify_apk', return_value=signer), tempfile.TemporaryDirectory() as temp:
                version, revision, _ = apks.version_info((apks.ROOT / 'pubspec.yaml').read_text('utf8'))
                dest = Path(temp) / 'dist'
                with self.assertRaisesRegex(ValueError, f'certificate for {invalid_mode}'):
                    apks.verify_set(modes, 'nm', f'v{version}+{revision}', dest, stable)
                self.assertFalse(dest.exists())
        for selected, digest in ((('debug',), stable), (modes, ''), (modes, 'x' * 64)):
            with self.assertRaisesRegex(ValueError, 'SHA-256'):
                apks.verify_set(selected, 'nm', release_certificate=digest)

    @patch.object(apks, 'build_tools', return_value=Path('tools'))
    def test_only_verified_sets_are_staged(self, _tools):
        with tempfile.TemporaryDirectory() as directory, patch.object(apks, 'OUTPUT', Path(directory)):
            version, revision, _ = apks.version_info((apks.ROOT / 'pubspec.yaml').read_text('utf8'))
            tag = f'v{version}+{revision}'
            dest = Path(directory) / 'dist'
            modes = ('debug', 'release')
            with patch.object(apks, 'verify_apk', side_effect=['a', 'a', 'b', 'a']):
                with self.assertRaisesRegex(ValueError, 'signing keys'):
                    apks.verify_set(modes, 'nm', tag, dest)
            self.assertFalse(dest.exists())

            def check(apk, abis, mode, *_):
                apk.write_text(','.join(sorted(abis)), 'utf8')
                return mode

            with patch.object(apks, 'verify_apk', side_effect=check) as verify:
                apks.verify_set(modes, 'nm', tag, dest)
                self.assertEqual(verify.call_count, 8)
            self.assertEqual(len(list(dest.iterdir())), 6)
            for mode in modes:
                for abi in ('arm64-v8a', 'armeabi-v7a', ''):
                    name = f'ArcadiaPlus-{tag}-android{("-" + abi) if abi else ""}-{mode}.apk'
                    self.assertEqual((dest / name).read_text('utf8'), abi or 'arm64-v8a,armeabi-v7a,x86_64')
