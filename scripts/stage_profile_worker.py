"""Build and verify the desktop profile worker in a Flutter bundle."""

import argparse
from pathlib import Path
import shutil
import subprocess
import sys

from check_standalone import check_worker


ROOT = Path(__file__).resolve().parents[1]


def build(target_dir, target=None):
    command = ['cargo', 'build', '--manifest-path', 'rust/Cargo.toml', '--locked',
               '--release', '--features', 'standalone', '--bin', 'arcadia-core',
               '--target-dir', target_dir]
    if target is not None:
        command.extend(['--target', target])
    subprocess.run(command, cwd=ROOT, check=True)
    executable = 'arcadia-core.exe' if sys.platform == 'win32' else 'arcadia-core'
    return target_dir / (target or '') / 'release' / executable


def stage(bundle):
    target_dir = ROOT / 'rust/target'
    if sys.platform == 'darwin':
        destination = bundle / 'Contents/MacOS/arcadia-core'
        if not destination.parent.is_dir():
            raise ValueError('Expected a built macOS application bundle')
        binaries = [build(target_dir, f'{arch}-apple-darwin') for arch in ('aarch64', 'x86_64')]
        subprocess.run(['lipo', '-create', *binaries, '-output', destination], check=True)
        subprocess.run(['codesign', '--force', '--sign', '-', destination], check=True)
        subprocess.run(['codesign', '--force', '--sign', '-',
                        '--preserve-metadata=identifier,entitlements,flags', bundle], check=True)
        subprocess.run(['codesign', '--verify', '--deep', '--strict', bundle], check=True)
    else:
        executable = build(target_dir)
        destination = bundle / executable.name
        shutil.copy2(executable, destination)

    check_worker(destination)
    return destination


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bundle', type=Path)
    args = parser.parse_args()
    bundle = args.bundle.resolve(strict=True)
    if not bundle.is_dir():
        parser.error('Expected a Flutter release bundle directory')
    print(f'Profile worker verified: {stage(bundle)}')
