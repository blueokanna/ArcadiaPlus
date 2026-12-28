"""Verify the actual standalone executable on a loopback-only profile."""

import argparse
import json
import os
from pathlib import Path
import socket
import socketserver
import struct
import subprocess
import tempfile
import threading

from benchmark_proxy_latency import Echo, HOST, listening_process, proxy_round_trip, read_exact


def check_copies(executable, directory, profile):
    rules = directory / 'rules.toml'
    rules.write_text('rules = ["DOMAIN,copy.example,REJECT"]', encoding='utf-8')
    copied = subprocess.run([executable, '--rules-copy', rules, profile], capture_output=True, timeout=15)
    copied.check_returncode()
    result = json.loads(copied.stdout)
    merged = json.loads(result['json'])
    if result['report']['rules'] != 1 or merged['rules'][0]['payload'] != 'copy.example':
        raise RuntimeError('A copied rule did not take precedence')
    mixed = directory / 'review.sgmodule'
    mixed.write_text(r'''[Rule]
DOMAIN,review.example,REJECT
[Script]
filter = type=http-response, pattern=^https://review[.]example/, script-path=https://static.invalid/filter.js, requires-body=true
clock = type=cron, cronexp='0 8 * * *', script-path=https://static.invalid/clock.js
[MITM]
hostname = %APPEND% review.example''', encoding='utf-8')
    result = json.loads(subprocess.check_output([executable, '--module-copy', mixed, profile], timeout=15))
    merged = json.loads(result['json'])
    if (result['http']['scripts'] != ['https://static.invalid/filter.js']
            or not result['http']['script_body']
            or result['report']['tasks']['scripts'][0]['name'] != 'clock'
            or any(item['type'] == 'mitm' for item in merged['inbounds'])
            or 'static.invalid' in result['json']):
        raise RuntimeError('HTTP or scheduled actions were lost or activated during review')
    mixed.write_text('[Rule]\nDOMAIN,private.example,missing-target', encoding='utf-8')
    rejected = subprocess.run([executable, '--module-copy', mixed, profile], capture_output=True, timeout=15)
    if rejected.returncode != 1 or rejected.stdout or b'private.example' in rejected.stderr:
        raise RuntimeError('Invalid module produced output or exposed its contents')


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
    # Check the opt-in process path with a terminating guest only.
    unbounded = subprocess.check_output([executable, '--transform-unbounded', script, profile], timeout=15)
    if json.loads(unbounded) != json.loads(expanded.read_bytes()):
        raise RuntimeError('Trusted modes disagree on the transformed profile')

    guest = directory / 'local.js'
    guest.write_text('async function main(config) { await Promise.resolve(); '
                     'config.rules.unshift("DOMAIN,js.example,REJECT"); return config; }', encoding='utf-8')
    original = directory / 'input.json'
    original.write_text('{"rules":["MATCH,DIRECT"]}', encoding='utf-8')
    for mode in ['--transform', '--transform-trusted', '--transform-unbounded']:
        js = subprocess.check_output([executable, mode, guest, original], timeout=30)
        if b'js.example' not in js or b'function main' in js:
            raise RuntimeError('QuickJS WASM returned an unexpected profile')
    multiple = directory / 'multiple.json'
    multiple.write_bytes(original.read_bytes() + b',{}')
    failed = subprocess.run([executable, '--transform', guest, multiple], capture_output=True, timeout=30)
    if failed.returncode != 1 or failed.stdout:
        raise RuntimeError('Expected exactly one JSON object in the guest request')
    guest.write_text('const fn = async c => { console.log("private"); return c; }; export default fn;', encoding='utf-8')
    exported = subprocess.run([executable, '--transform', guest, original], capture_output=True, timeout=30, check=True)
    if json.loads(exported.stdout) != json.loads(original.read_bytes()) or b'private' in exported.stderr:
        raise RuntimeError('The self-contained JS module failed to preserve its input or leaked diagnostics')
    guest.write_text('function main() { throw Error("private"); }', encoding='utf-8')
    failed = subprocess.run([executable, '--transform', guest, original], capture_output=True, timeout=30)
    if failed.returncode != 1 or failed.stdout or b'private' in failed.stderr:
        raise RuntimeError('A failed JS policy leaked a result or exception')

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


def check_worker(executable):
    guest = (Path(__file__).resolve().parents[1] / 'assets/profile-js.wasm').read_bytes()

    def exchange(source, *, disconnect=False):
        profile = {'rules': ['MATCH,DIRECT'], 'mixed-port': 7897}
        args = ['ab' * 104, source, profile]
        request = json.dumps({'args': args}).encode('utf-8')
        with subprocess.Popen([executable, '--reviewed-stdio-v1'], stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as worker:
            try:
                worker.stdin.write(struct.pack('<II', len(guest), len(request)))
                worker.stdin.write(guest)
                worker.stdin.write(request)
                worker.stdin.flush()
                if disconnect:
                    worker.stdin.close()
                code = worker.wait(timeout=15)
                return code, worker.stdout.read(), worker.stderr.read()
            finally:
                if worker.poll() is None:
                    worker.kill()

    code, output, errors = exchange('async function main(c) { c["mixed-port"]++; return c; }')
    if code or errors or json.loads(output) != {'rules': ['MATCH,DIRECT'], 'mixed-port': 7898}:
        raise RuntimeError('The desktop worker failed to preserve the Clash profile')
    code, output, errors = exchange('function main() { throw new Error("private"); }')
    if code != 5 or output or errors:
        raise RuntimeError('The desktop worker leaked output or diagnostics after a script error')
    code, output, errors = exchange('function main() { while (true) {} }', disconnect=True)
    if code != 3 or output or errors:
        raise RuntimeError('The desktop worker did not cancel after its parent closed the pipe')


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
        version = subprocess.check_output([executable, '--version'], timeout=15)
        print(version.decode().strip())
        subprocess.run([executable, '--check', profile], check=True, timeout=15)
        check_copies(executable, directory, profile)
        check_transforms(executable, directory, profile)
        check_worker(executable)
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
    print('Profile validation, WASM limits, worker cancellation, SOCKS5 routing and shutdown passed')


if __name__ == '__main__':
    main()
