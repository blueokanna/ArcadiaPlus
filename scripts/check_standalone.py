"""Verify the actual standalone executable on a loopback-only profile."""

import argparse
import json
import os
from pathlib import Path
import socket
import socketserver
import subprocess
import tempfile
import threading

from benchmark_proxy_latency import Echo, HOST, listening_process, proxy_round_trip, read_exact


def check_transforms(executable, directory, profile):
    # wasm32 identity transform with exported memory, alloc and transform.
    module = bytes.fromhex(
        '0061736d01000000010c0260017f017f60027f7f017e'
        '03030200010503010001071e03066d656d6f7279020005616c6c6f630000'
        '097472616e73666f726d00010a0c02040041000b05002001ad0b'
    )
    script = directory / 'transform.wasm'
    script.write_bytes(module)
    output = subprocess.check_output([executable, '--transform', script, profile], timeout=15)
    if 'rules' not in json.loads(output):
        raise RuntimeError('The bounded transform lost the rules')

    # An initial 1,025-page memory exceeds the 64 MiB in-app ceiling.
    script.write_bytes(module.replace(bytes.fromhex('0503010001'), bytes.fromhex('050401008108')))
    rejected = subprocess.run([executable, '--transform', script, profile],
                              capture_output=True, timeout=15)
    if rejected.returncode != 1 or rejected.stdout:
        raise RuntimeError('The bounded transform accepted oversized guest memory')
    expanded = directory / 'transformed.json'
    with expanded.open('wb') as output:
        subprocess.run([executable, '--transform-trusted', script, profile],
                       stdout=output, timeout=15, check=True)
    subprocess.run([executable, '--check', expanded], timeout=15, check=True)

    # With 4,097 pages, even the expanded mode must reject before allocation.
    script.write_bytes(module.replace(bytes.fromhex('0503010001'), bytes.fromhex('050401008120')))
    rejected = subprocess.run([executable, '--transform-trusted', script, profile],
                              capture_output=True, timeout=15)
    if rejected.returncode != 1 or rejected.stdout:
        raise RuntimeError('The expanded transform accepted oversized guest memory')

    # Replace transform with an unconditional WebAssembly loop.
    script.write_bytes(module[:-14] + bytes.fromhex('0a1002040041000b090003400c000b42000b'))
    rejected = subprocess.run([executable, '--transform', script, profile],
                              capture_output=True, timeout=15)
    if (rejected.returncode != 1 or rejected.stdout
            or b'exhausted its resource budget' not in rejected.stderr):
        raise RuntimeError('A runaway transform did not stop at its resource limit')


def check(executable, directory):
    profile = directory / '规则 profile.yaml'
    with socketserver.TCPServer((HOST, 0), Echo) as origin, socket.socket() as reservation:
        destination = origin.server_address[1]
        reservation.bind((HOST, 0))
        port = reservation.getsockname()[1]
        profile.write_text(f'''mixed-port: {port}
bind-address: {HOST}
allow-lan: false
mode: rule
log-level: silent
dns: {{enable: false}}
rules: ["DST-PORT,{destination},DIRECT", "MATCH,REJECT"]
''', encoding='utf-8')
        subprocess.run([executable, '--version'], check=True, timeout=15)
        subprocess.run([executable, '--check', profile], check=True, timeout=15)
        check_transforms(executable, directory, profile)
        invalid = directory / 'invalid.yaml'
        invalid.write_text('rules: ["MATCH,undefined-outbound"]\n', encoding='utf-8')
        for command in ('--check', '--config'):
            run = subprocess.run([executable, command, invalid], capture_output=True, timeout=15)
            if run.returncode != 1 or not run.stderr:
                raise RuntimeError(f'{command} accepted an invalid profile: {run}')
        reservation.close()
        server = threading.Thread(target=origin.serve_forever, daemon=True)
        server.start()
        try:
            with listening_process([executable, '--config', profile], port, directory,
                                   graceful=True):
                proxy_round_trip(port, destination)
                with socket.create_connection((HOST, port), timeout=5) as client:
                    client.sendall(b'\x05\x01\x00')
                    if read_exact(client, 2) != b'\x05\x00':
                        raise RuntimeError('SOCKS5 negotiation failed')
                    # The origin never listens on the proxy port. A bad
                    # fallback would dial back into the mixed listener.
                    client.sendall(b'\x05\x01\x00\x01' + socket.inet_aton(HOST)
                                   + port.to_bytes(2, 'big'))
                    version, status = read_exact(client, 2)
                    if version != 5 or status == 0:
                        raise RuntimeError('The terminal reject rule was bypassed')
            if (directory / f'{executable.stem}.log').stat().st_size:
                raise RuntimeError('A silent profile emitted console logs')
            with socket.socket() as probe:
                probe.settimeout(1)
                if probe.connect_ex((HOST, port)) == 0:
                    raise RuntimeError('The listener remained open after shutdown')
        finally:
            origin.shutdown()
            server.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('executable', type=Path)
    args = parser.parse_args()
    path = args.executable
    if os.name == 'nt' and path.suffix.lower() != '.exe':
        path = path.with_suffix('.exe')
    with tempfile.TemporaryDirectory(prefix='arcadia-core-check-') as directory:
        check(path.resolve(strict=True), Path(directory))
    print('Profile validation, WASM limits, silent logging, SOCKS5 routing and shutdown passed')


if __name__ == '__main__':
    main()
