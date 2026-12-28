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
    def test_rejects_imports_and_truncation(self):
        guest = (assets.ASSETS / assets.GUEST).read_bytes()
        assets.check_guest(guest)
        for bad in (guest[:8], guest + b'\x02\x01\x00', guest[:-1], guest + b'\x01\x80',
                    guest + b'\x00\x80\x80\x80\x80\x10', guest + b'\x07\x00',
                    guest.replace(b'\x09transform\x00', b'\x09transform\x02', 1),
                    guest.replace(b'\x05alloc\x00', b'\x05other\x00', 1)):
            with self.assertRaises(ValueError):
                assets.check_guest(bad)

    def test_directory_and_archive_match_checkout(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            dest = root / 'data/flutter_assets/assets'
            dest.mkdir(parents=True)
            package = root / 'test.apk'
            with ZipFile(package, 'w') as archive:
                for name in (assets.GUEST, assets.NOTICE):
                    data = (assets.ASSETS / name).read_bytes()
                    (dest / name).write_bytes(data)
                    archive.writestr('assets/flutter_assets/assets/' + name, data)
            assets.verify(package)
            assets.verify(root)
            (dest / assets.NOTICE).write_bytes(b'wrong')
            with self.assertRaises(ValueError):
                assets.verify(root)
            with ZipFile(package, 'a') as archive:
                archive.writestr('other/flutter_assets/assets/' + assets.GUEST, b'wrong')
            with self.assertRaises(ValueError):
                assets.verify(package)
