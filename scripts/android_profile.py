"""Collect memory and frame statistics from a running Android app via ADB."""

import argparse
from pathlib import Path
import re
import subprocess
import time


def bounded_int(value):
    number = int(value)
    if not 1 <= number <= 60:
        raise argparse.ArgumentTypeError('expected an integer from 1 to 60')
    return number


def adb(*args):
    return subprocess.check_output(['adb', *args], timeout=30)


def collect(args):
    devices = (line.split() for line in adb('devices').decode('utf-8').splitlines())
    authorized = [fields[0] for fields in devices if len(fields) == 2 and fields[1] == 'device']
    if len(authorized) != 1:
        raise ValueError('Connect exactly one authorized Android device')
    device = ('-s', authorized[0], 'shell')
    try:
        pids = adb(*device, 'pidof', args.package).split()
    except subprocess.CalledProcessError as error:
        raise ValueError('Launch the app before collecting measurements') from error
    if not pids or not all(pid.isdigit() for pid in pids):
        raise ValueError('Launch the app before collecting measurements')
    args.output_dir.mkdir(parents=True, exist_ok=True)
    adb(*device, 'dumpsys', 'gfxinfo', args.package, 'reset')
    for sample in range(args.samples):
        data = adb(*device, 'dumpsys', 'meminfo', args.package)
        (args.output_dir / f'memory-{sample}.txt').write_bytes(data)
        if sample + 1 < args.samples:
            time.sleep(args.interval_seconds)
    frames = adb(*device, 'dumpsys', 'gfxinfo', args.package, 'framestats')
    (args.output_dir / 'frames.txt').write_bytes(frames)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--package', default='com.blueokanna.arcadiaplus')
    parser.add_argument('--samples', type=bounded_int, default=6)
    parser.add_argument('--interval-seconds', type=bounded_int, default=10)
    parser.add_argument('--output-dir', type=Path,
                        default=Path(__file__).resolve().parents[1] / 'build/android-profile')
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+', args.package):
        parser.error('expected an Android application ID')
    try:
        collect(args)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f'Android profiling failed: {error}\n')
    print(f'Saved measurements to {args.output_dir.resolve()}')


if __name__ == '__main__':
    main()
