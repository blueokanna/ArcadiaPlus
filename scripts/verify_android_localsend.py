#!/usr/bin/env python3
"""Verify two LocalSend transfers while one Android device runs ArcadiaPlus.

ADB stages each random file on the sender only. Select the receiver by its
LocalSend alias and accept the file on the other device. No root, app install,
automatic acceptance, network changes or port forwarding are involved.
"""

import argparse
from datetime import datetime, timezone
import hashlib
from ipaddress import IPv4Address
import json
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time

from verify_android_device import run, verify_apk, vpn_network


VPN = 'com.blueokanna.arcadiaplus'
LOCALSEND = 'org.localsend.localsend_app'
SIZE = 1024 * 1024 + 3
# Large exec-out responses can disconnect an emulator even after sha256sum succeeds.
READ_BLOCK = 16 * 1024
DIRECTORIES = ('/sdcard/Download', '/sdcard/Download/LocalSend')


def destinations(name):
    if not re.fullmatch(r'Corduit[0-9a-f]{24}\.bin', name):
        raise ValueError('Invalid transfer filename')
    return [f'{directory}/{name}' for directory in DIRECTORIES]


def wifi_address(adb):
    output = run(adb + ['shell', 'ip', '-o', '-4', 'addr', 'show', 'dev', 'wlan0']).stdout
    addresses = re.findall(r'\binet ([0-9.]+)/\d+ ', output)
    if len(addresses) != 1:
        raise RuntimeError('Expected one IPv4 address on wlan0')
    return IPv4Address(addresses[0])


def snapshot(left, right):
    for device in (left, right):
        if run(device + ['reverse', '--list']).stdout.strip():
            raise RuntimeError('Remove ADB reverse mappings before the transfer test')
    client = run(left + ['shell', 'dumpsys', 'connectivity']).stdout
    peer = run(right + ['shell', 'dumpsys', 'connectivity']).stdout
    network = vpn_network(client, VPN)
    wifi = re.compile(r'network\{\d+\}[^\r\n]*ni\{WIFI CONNECTED\b')
    if not network or not wifi.search(client) or not wifi.search(peer) or re.search(
            r'network\{\d+\}[^\r\n]*ni\{VPN CONNECTED\b', peer):
        raise RuntimeError('Expected ArcadiaPlus on the first device and Wi-Fi without VPN on the peer')
    addresses = wifi_address(left), wifi_address(right)
    if addresses[0] == addresses[1]:
        raise RuntimeError('The devices must have distinct Wi-Fi addresses')
    return network, addresses


def stage(sender, receiver, path):
    paths = destinations(path.name)
    for device in (sender, receiver):
        for remote in paths:
            run(device + ['shell', 'test', '!', '-e', remote])
    data = secrets.token_bytes(SIZE)
    with path.open('xb') as output:
        output.write(data)
    digest = hashlib.sha256(data).hexdigest()
    run(sender + ['push', path, paths[0]])
    if run(sender + ['shell', 'sha256sum', paths[0]]).stdout.split()[:1] != [digest]:
        raise RuntimeError('Sender file differs from the generated payload')
    return digest


def compare_receipt(receiver, remote, path, digest, deadline):
    checksum = hashlib.sha256()
    with path.open('rb') as source:
        for index, offset in enumerate(range(0, SIZE, READ_BLOCK)):
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError('Receiver readback exceeded the transfer deadline')
            block = subprocess.check_output(
                [*receiver, 'exec-out', 'dd', f'if={remote}', f'bs={READ_BLOCK}', f'skip={index}',
                 'count=1', 'status=none'], timeout=min(remaining, 10))
            if len(block) != min(READ_BLOCK, SIZE - offset) or block != source.read(READ_BLOCK):
                raise RuntimeError(f'Receiver readback differs at block {index}')
            checksum.update(block)
        if source.read(1) or checksum.hexdigest() != digest:
            raise RuntimeError('Source or receiver changed during readback')
    return checksum.hexdigest()


def verify_receipt(receiver, path, digest, timeout):
    paths = destinations(path.name)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = run(receiver + ['shell', 'stat', '-c', '%s:%n', *paths], check=False, timeout=10)
        errors = result.stderr.splitlines()
        if result.returncode and (not errors or any('No such file or directory' not in line for line in errors)):
            raise RuntimeError('Unable to inspect receiver storage over ADB')
        found = [(int(size), name) for size, _, name in (line.partition(':') for line in result.stdout.splitlines())
                 if name in paths and size.isdecimal()]
        if len(found) > 1:
            raise RuntimeError('Multiple copies of the challenge appeared on the receiver')
        if found and found[0][0] >= SIZE:
            size, remote = found[0]
            if size != SIZE:
                raise RuntimeError('Unexpected received file size')
            actual = run(receiver + ['shell', 'sha256sum', remote]).stdout.split()[:1]
            if actual != [digest]:
                # A receiver can allocate the full file before the final write.
                if time.monotonic() + 1 < deadline:
                    time.sleep(1)
                    continue
                raise RuntimeError('Receiver SHA-256 differs from the sender')
            return compare_receipt(receiver, remote, path, digest, deadline)
        time.sleep(1)
    raise TimeoutError('No complete file in Download or Download/LocalSend')


def device_info(adb):
    package = run(adb + ['shell', 'dumpsys', 'package', LOCALSEND]).stdout
    versions = set(re.findall(r'^\s*versionName=([\w.+-]+)\s*$', package, re.M))
    if len(versions) != 1:
        raise RuntimeError('Expected one installed LocalSend version')

    def prop(key):
        return run(adb + ['shell', 'getprop', key]).stdout.strip()

    return {'localsend': versions.pop(), 'api': int(prop('ro.build.version.sdk')),
            'abi': prop('ro.product.cpu.abi'), 'qemu': prop('ro.kernel.qemu') == '1'}


def verify(left, right, apk, timeout, report):
    state = snapshot(left, right)
    report.update(vpn_network=state[0], apk_sha256=verify_apk(left, VPN, apk),
                  devices=[device_info(left), device_info(right)])
    with tempfile.TemporaryDirectory() as directory:
        for direction, sender, receiver in [('out', left, right), ('in', right, left)]:
            if snapshot(left, right) != state:
                raise RuntimeError('VPN or Wi-Fi changed before transfer')
            source = Path(directory) / ('Corduit' + secrets.token_hex(12) + '.bin')
            digest = stage(sender, receiver, source)
            row = {'direction': direction, 'name': source.name, 'bytes': SIZE, 'sender_sha256': digest}
            report['transfers'].append(row)
            print('VPN device to peer' if direction == 'out' else 'Peer to VPN device', flush=True)
            print(f'Send Download/{source.name} by alias in LocalSend and accept on the receiver.', flush=True)
            row['receiver_sha256'] = verify_receipt(receiver, source, digest, timeout)
            if snapshot(left, right) != state:
                raise RuntimeError('VPN or Wi-Fi changed during transfer')
    if verify_apk(left, VPN, apk) != report['apk_sha256']:
        raise RuntimeError('ArcadiaPlus changed during the test')
    report['passed'] = True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--adb', default='adb')
    parser.add_argument('--vpn-device', required=True)
    parser.add_argument('--peer', required=True)
    parser.add_argument('--apk', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--timeout', type=int, default=180, help='Seconds per direction')
    args = parser.parse_args()
    if args.peer == args.vpn_device or not 1 <= args.timeout <= 1800:
        parser.error('Select two distinct devices and a timeout of 1 to 1800 seconds')
    devices = {line.split()[0] for line in run([args.adb, 'devices']).stdout.splitlines()
               if len(line.split()) == 2 and line.split()[1] == 'device'}
    if not {args.vpn_device, args.peer} <= devices:
        parser.error('Both serials must be connected and authorized')
    report = {'time_utc': datetime.now(timezone.utc).isoformat(), 'passed': False, 'transfers': []}
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open('x', encoding='utf8') as output:
        try:
            verify([args.adb, '-s', args.vpn_device], [args.adb, '-s', args.peer], args.apk, args.timeout, report)
        except Exception as exc:
            report['error'] = type(exc).__name__
            raise
        finally:
            print(json.dumps(report, indent=2), file=output)
    print(f'Both transfers matched. Report saved to {args.output}')


if __name__ == '__main__':
    main()
