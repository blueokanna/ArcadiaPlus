from pathlib import Path, PurePosixPath
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_no_vendor_directories import forbidden_directories


@unittest.skipUnless(shutil.which('git'), 'Git is required')
class VendorDirectoryTests(unittest.TestCase):
    def test_ignores_build_cache_but_checks_tracked_and_new_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            subprocess.run(['git', 'init', '-q'], cwd=root, check=True)
            (root / '.gitignore').write_text('/.build/\n', encoding='utf-8')
            build = root / '.build/vendor/generated.txt'
            build.parent.mkdir(parents=True)
            build.write_text('generated', encoding='utf-8')
            self.assertEqual(forbidden_directories(root), set())

            source = root / 'lib/Third_Party/new.txt'
            source.parent.mkdir(parents=True)
            source.write_text('source', encoding='utf-8')
            subprocess.run(['git', 'add', '-f', '.build/vendor/generated.txt'], cwd=root, check=True)
            self.assertEqual(forbidden_directories(root), {
                PurePosixPath('.build/vendor'), PurePosixPath('lib/Third_Party'),
            })
