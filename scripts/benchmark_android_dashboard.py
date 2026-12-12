"""Compare cold activity launches and foreground PSS on a prepared Android emulator."""

import argparse
import json
import re
import statistics
import subprocess
import time


PACKAGES = ('com.blueokanna.arcadiaplus', 'com.github.metacubex.clash.meta')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('serial', help='adb serial of the test device with both release APKs installed')
    options = parser.parse_args()

    def shell(*args):
        return subprocess.check_output(['adb', '-s', options.serial, 'shell', *args],
                                       text=True, encoding='utf-8', errors='replace', timeout=60)

    activities = {}
    for package in PACKAGES:
        activity = shell('cmd', 'package', 'resolve-activity', '--brief',
                         '-a', 'android.intent.action.MAIN', '-c', 'android.intent.category.LAUNCHER', package)
        component = activity.strip().splitlines()[-1]
        if not component.startswith(package + '/'):
            raise RuntimeError(f'No launcher activity for {package}')
        activities[package] = component

    samples = {package: [] for package in PACKAGES}
    for package in PACKAGES:
        shell('am', 'force-stop', package)
    for round_index in range(6):
        for package in (PACKAGES if round_index % 2 == 0 else reversed(PACKAGES)):
            try:
                launch = shell('am', 'start', '-W', '-n', activities[package])
                duration = re.search(r'^TotalTime:\s*(\d+)', launch, re.MULTILINE)
                if 'Status: ok' not in launch or 'LaunchState: COLD' not in launch or not duration:
                    raise RuntimeError(f'Cold launch failed for {package}: {launch}')
                time.sleep(10)
                activity = shell('dumpsys', 'activity', 'activities')
                if not re.search(r'(?m)^.*(?:topResumedActivity|mResumedActivity)=.*\b' + re.escape(package) + r'/', activity):
                    raise RuntimeError(f'{package} did not reach the foreground')
                pids = []
                for line in shell('ps', '-A', '-w', '-o', 'PID,NAME').splitlines()[1:]:
                    fields = line.split()
                    if len(fields) == 2 and (fields[1] == package or fields[1].startswith(package + ':')):
                        pids.append(fields[0])
                if not pids:
                    raise RuntimeError(f'No process found for {package}')
                pss_kib = 0
                for pid in pids:
                    total = re.search(r'TOTAL PSS:\s*(\d+)', shell('dumpsys', 'meminfo', pid))
                    if not total:
                        raise RuntimeError(f'No PSS reading for {package}, PID {pid}')
                    pss_kib += int(total[1])
                if round_index:
                    samples[package].append({'launch_ms': int(duration[1]), 'pss_kib': pss_kib})
            finally:
                shell('am', 'force-stop', package)

    for package, rows in samples.items():
        print(json.dumps({'package': package, 'samples': rows,
                          'median_launch_ms': statistics.median(r['launch_ms'] for r in rows),
                          'median_pss_kib': statistics.median(r['pss_kib'] for r in rows)}))


if __name__ == '__main__':
    main()
