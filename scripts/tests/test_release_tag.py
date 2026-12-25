from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / 'release_tag.sh'
TAG = 'v1.1.4+1'


@unittest.skipUnless(shutil.which('bash') and shutil.which('git'), 'Bash and Git are required')
class ReleaseTagTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name)
        self.checkout = root / 'build'
        self.checkout.mkdir()
        remote = root / 'origin.git'
        self.git('init', '--bare', '--initial-branch=main', str(remote))
        self.git('init', '--initial-branch=main')
        self.git('config', 'user.name', 'Release Test')
        self.git('config', 'user.email', 'release@example.test')
        self.git('config', 'commit.gpgSign', 'false')
        self.git('config', 'tag.gpgSign', 'false')
        self.git('remote', 'add', 'origin', str(remote))
        self.git('commit', '--allow-empty', '-m', 'Release source')
        self.git('push', 'origin', 'HEAD:refs/heads/main')
        self.commit = self.git('rev-parse', 'HEAD')

    def git(self, *args):
        return subprocess.run(
            ['git', *args], cwd=self.checkout, capture_output=True, text=True, check=True, timeout=15,
        ).stdout.strip()

    def release_tag(self, mode, commit):
        args = ['bash', SCRIPT.as_posix(), mode, TAG, commit]
        if mode == 'pin':
            args.append('main')
        return subprocess.run(args, cwd=self.checkout, capture_output=True, text=True, timeout=15)

    def advance_default_branch(self):
        self.git('commit', '--allow-empty', '-m', 'Next change')
        self.git('push', 'origin', 'HEAD:refs/heads/main')
        return self.git('rev-parse', 'HEAD')

    def test_pin_creates_exact_tag_and_verification_survives_branch_movement(self):
        missing = self.release_tag('verify', self.commit)
        self.assertNotEqual(missing.returncode, 0)
        self.assertIn('is missing', missing.stderr)
        for _ in range(2):
            pinned = self.release_tag('pin', self.commit)
            self.assertEqual(pinned.returncode, 0, pinned.stderr)
        next_commit = self.advance_default_branch()
        verified = self.release_tag('verify', self.commit)
        self.assertEqual(verified.returncode, 0, verified.stderr)
        retried = self.release_tag('pin', self.commit)
        self.assertEqual(retried.returncode, 0, retried.stderr)
        wrong_commit = self.release_tag('pin', next_commit)
        self.assertNotEqual(wrong_commit.returncode, 0)
        self.assertIn('different commit', wrong_commit.stderr)
        self.assertEqual(self.git('ls-remote', 'origin', f'refs/tags/{TAG}').split()[0], self.commit)

    def test_stale_dispatch_cannot_create_a_new_tag(self):
        self.advance_default_branch()
        result = self.release_tag('pin', self.commit)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('default branch moved', result.stderr)
        self.assertEqual(self.git('ls-remote', 'origin', f'refs/tags/{TAG}'), '')

    def test_annotated_tag_is_verified_against_its_peeled_commit(self):
        self.git('tag', '-a', TAG, '-m', 'Release tag')
        self.git('push', 'origin', f'refs/tags/{TAG}')
        verified = self.release_tag('verify', self.commit)
        self.assertEqual(verified.returncode, 0, verified.stderr)
