import importlib.util
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile


spec = importlib.util.spec_from_file_location(
    'check_profile_assets', Path(__file__).resolve().parents[1] / 'check_profile_assets.py'
)
assets = importlib.util.module_from_spec(spec)
spec.loader.exec_module(assets)


class ProfileAssetTests(unittest.TestCase):
    def test_archive_and_directory_reject_stale_assets(self):
        for name in assets.REMOVED:
            with self.subTest(name=name), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                dest = root / 'data/flutter_assets'
                dest.mkdir(parents=True)
                (dest / 'AssetManifest.bin').write_bytes(b'manifest')
                package = root / 'test.apk'
                with ZipFile(package, 'w') as archive:
                    archive.writestr('assets/flutter_assets/AssetManifest.bin', b'manifest')
                assets.verify(package)
                assets.verify(root)
                (dest / name.upper()).write_bytes(b'stale')
                with self.assertRaises(ValueError):
                    assets.verify(root)
                with ZipFile(package, 'a') as archive:
                    archive.writestr('assets/flutter_assets/assets/' + name, b'stale')
                with self.assertRaises(ValueError):
                    assets.verify(package)
