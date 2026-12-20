#!/usr/bin/env python3
"""Check the strict Native VPN panel on a stopped userdebug emulator.

Start on Home with no active capture. The only actions are navigation and
opening/closing the network stack description. Screenshots are opt-in because
the settings page may also display user-defined domain filters.
"""

import argparse
from pathlib import Path
import re
import subprocess
from xml.etree import ElementTree

from benchmark_android_vpn import Dashboard, PACKAGE, run


LABELS = {
    'settings': ('Settings', '设置', '設定'),
    'network': ('Network Settings', '网络设置', '網路設定'),
    'home': ('Home', '首页', '首頁'),
    'stack': ('SolidTCP',),
    'vpn': ('Android VPN',),
    'strict': ('Strict', '严格'),
    'description': ('Corduit uses SolidTCP for TCP, UDP and DNS over IPv4 and IPv6.',
                    'Corduit 使用 SolidTCP 处理 IPv4 和 IPv6 的 TCP、UDP 与 DNS 流量。'),
}
MODES = ('Native', 'Hijack', 'Auto', 'Disabled')
CONTROL = {text: key for key, names in LABELS.items() for text in names}
CONTROL.update({mode: mode for mode in MODES})


def controls(xml):
    """Retain only known controls and their Android accessibility state."""
    if '</hierarchy>' not in xml:
        return {}
    root = ElementTree.fromstring(xml.split('</hierarchy>', 1)[0] + '</hierarchy>')
    found = {}
    for node in root.iter('node'):
        if node.get('package') != PACKAGE:
            continue
        bounds = re.fullmatch(r'\[(\d+),(\d+)\]\[(\d+),(\d+)\]', node.get('bounds', ''))
        if not bounds:
            continue
        left, top, right, bottom = map(int, bounds.groups())
        if right <= left or bottom <= top:
            continue
        label = node.get('content-desc') or node.get('text') or ''
        lines = [line.strip() for line in label.splitlines()]
        for line in lines:
            key = CONTROL.get(line)
            if key == 'stack' and (node.get('clickable') != 'true' or
                                   lines not in (['Network stack', 'SolidTCP'], ['网络堆栈', 'SolidTCP'])):
                raise RuntimeError('SolidTCP must expose a separate clickable row')
            if key:
                found[key] = (node.get('enabled'), node.get('selected'),
                              (left + right) // 2, (top + bottom) // 2)
    return found


def check_panel(view, expanded):
    for key in ('vpn', 'stack', 'strict', *MODES):
        if key not in view:
            raise RuntimeError(f'Missing control {key}')
    if ('description' in view) != expanded:
        raise RuntimeError('Unexpected network stack expansion state')
    for mode in MODES:
        enabled = 'true' if mode in ('Native', 'Hijack') else 'false'
        selected = 'true' if mode == 'Native' else 'false'
        if view[mode][:2] != (enabled, selected):
            raise RuntimeError(f'Unexpected {mode} enabled/selected state {view[mode][:2]}')


def verify(dashboard, apk, screenshots=None):
    dashboard.network(False)
    dashboard.require_no_root_capture()
    digest = dashboard.check_apk(apk)

    def locate(key, *, tap=False, expanded=None):
        for attempt in range(6):
            result = run([*dashboard.adb, 'exec-out', 'uiautomator', 'dump', '/dev/tty'], timeout=20)
            view = controls(result.stdout)
            if expanded is not None and ('description' in view) != expanded:
                continue
            if key in view:
                enabled, _, x, y = view[key]
                if tap:
                    if enabled != 'true':
                        continue
                    dashboard.shell('input', 'tap', str(x), str(y))
                return view
            if key == 'network' and attempt in (1, 3) and 'home' in view:
                x, y = view['home'][2:]
                dashboard.shell('input', 'swipe', str(x), str(y * 3 // 4),
                                str(x), str(y // 3), '480')
        raise RuntimeError(f'Could not locate {key} in the expected state')

    dashboard.shell('am', 'start', '-W', '-n', PACKAGE + '/.MainActivity')
    dashboard.wait('stopped')
    locate('settings', tap=True)
    try:
        locate('network', tap=True)
        try:
            for name, expanded in [('collapsed', False), ('expanded', True), (None, False)]:
                view = locate('Native', expanded=expanded)
                check_panel(view, expanded)
                if name is not None:
                    if screenshots:
                        screenshots.mkdir(parents=True, exist_ok=True)
                        image = subprocess.check_output([*dashboard.adb, 'exec-out', 'screencap', '-p'], timeout=20)
                        if not image.startswith(b'\x89PNG\r\n\x1a\n'):
                            raise RuntimeError('Invalid screenshot')
                        (screenshots / f'network-{name}.png').write_bytes(image)
                    locate('stack', tap=True)
        finally:
            dashboard.shell('input', 'keyevent', 'BACK')
    finally:
        locate('home', tap=True)
        dashboard.wait('stopped')
    dashboard.network(False)
    dashboard.require_no_root_capture()
    if digest != dashboard.check_apk(apk):
        raise RuntimeError('APK changed during the UI check')
    return digest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--apk', type=Path, required=True)
    parser.add_argument('--screenshots', type=Path, help='Save two settings screenshots in this directory')
    args = parser.parse_args()
    print('Verified strict Native, locked options and SolidTCP expansion on',
          verify(Dashboard(args.serial), args.apk, args.screenshots))
