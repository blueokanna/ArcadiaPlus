"""Compare fresh SOCKS5 connections through the Windows release DLL and a Mihomo executable."""

import argparse
from concurrent.futures import ProcessPoolExecutor
from contextlib import ExitStack, contextmanager
import ctypes
import hashlib
import ipaddress
import json
import math
import multiprocessing
import os
from pathlib import Path
import signal
import socket
import socketserver
import statistics
import struct
import subprocess
import tempfile
import threading
import time


HOST = '127.0.0.1'
PAYLOAD = bytes(range(256))


def read_exact(stream, size):
    data = bytearray()
    while len(data) < size:
        chunk = stream.recv(size - len(data))
        if not chunk:
            raise EOFError('Connection closed before the expected reply')
        data.extend(chunk)
    return data


class Echo(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(5)
        self.request.sendall(read_exact(self.request, len(PAYLOAD)))


def windows_io_timeout(stream):
    # Keep recv/send in blocking mode with kernel deadlines. Python's timeout
    # mode adds a userspace readiness wait before each socket operation.
    stream.setsockopt(socket.SOL_SOCKET, socket.SO_RCVTIMEO, 5000)
    stream.setsockopt(socket.SOL_SOCKET, socket.SO_SNDTIMEO, 5000)


class WindowsBlockingEcho(socketserver.BaseRequestHandler):
    def handle(self):
        windows_io_timeout(self.request)
        self.request.sendall(read_exact(self.request, len(PAYLOAD)))


def connect_socks5(client, destination):
    """Open a SOCKS5 tunnel to the loopback echo server on an existing socket."""
    client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    client.sendall(b'\x05\x01\x00')
    if read_exact(client, 2) != b'\x05\x00':
        raise ValueError('SOCKS5 greeting failed')
    client.sendall(b'\x05\x01\x00\x01' + socket.inet_aton(HOST) + struct.pack('!H', destination))
    version, status, _, kind = read_exact(client, 4)
    if (version, status) != (5, 0):
        raise ValueError(f'SOCKS5 CONNECT failed ({version}, {status})')
    address_size = read_exact(client, 1)[0] if kind == 3 else {1: 4, 4: 16}[kind]
    read_exact(client, address_size + 2)


def proxy_round_trip(port, destination, *, blocking_windows_io=False):
    with socket.create_connection((HOST, port), timeout=None if blocking_windows_io else 5) as client:
        if blocking_windows_io:
            windows_io_timeout(client)
        connect_socks5(client, destination)
        client.sendall(PAYLOAD)
        if read_exact(client, len(PAYLOAD)) != PAYLOAD:
            raise ValueError('Unexpected echo payload')


class Response(ctypes.Structure):
    _fields_ = [('code', ctypes.c_int32), ('data', ctypes.c_void_p)]


def corduit_config(port, networks):
    return {
        'general': {'mode': 'rule', 'ipv6': False, 'mixed_port': port, 'bind_address': HOST,
                    'allow_lan': False, 'log_level': 'silent', 'tcp_concurrent': False},
        'dns': {'enable': False, 'listen': '127.0.0.1:0', 'nameservers': [],
                'fallback': [], 'enhanced_mode': 'normal'},
        'inbounds': [{'tag': 'mixed', 'inbound_type': 'mixed', 'listen': HOST, 'port': port, 'options': '{}'}],
        'outbounds': [{'tag': tag, 'outbound_type': tag.lower(), 'options': '{}'} for tag in ('DIRECT', 'REJECT')],
        'rules': [{'rule_type': 'ip_cidr', 'payload': cidr, 'outbound': 'DIRECT', 'no_resolve': True}
                  for cidr in networks] + [{'rule_type': 'match', 'payload': '', 'outbound': 'REJECT'}],
    }


@contextmanager
def corduit(dll, port, networks):
    api = ctypes.CDLL(str(dll))
    api.corduit_call.argtypes = [ctypes.c_char_p, ctypes.c_char_p]
    api.corduit_call.restype = Response
    api.corduit_string_free.argtypes = [ctypes.c_void_p]
    api.corduit_string_free.restype = None

    def call(method, **arguments):
        result = api.corduit_call(method.encode(), json.dumps(arguments).encode())
        try:
            if result.code:
                raise RuntimeError(ctypes.string_at(result.data).decode())
        finally:
            api.corduit_string_free(result.data)

    call('initialize_corduit', config_json=json.dumps(corduit_config(port, networks)))
    try:
        call('start_corduit')
        yield
    finally:
        call('stop_corduit')


def clash_config(port, networks):
    return {
        'mode': 'rule', 'mixed-port': port, 'allow-lan': False, 'bind-address': HOST, 'ipv6': False,
        'log-level': 'silent', 'find-process-mode': 'off', 'dns': {'enable': False},
        'tun': {'enable': False}, 'rules': [f'IP-CIDR,{cidr},DIRECT,no-resolve' for cidr in networks] + ['MATCH,REJECT'],
    }


@contextmanager
def mihomo(executable, port, networks, directory):
    config = directory / 'config.json'
    config.write_text(json.dumps(clash_config(port, networks)), encoding='utf-8')
    with listening_process([executable, '-d', directory, '-f', config], port, directory) as process:
        yield process


@contextmanager
def listening_process(command, port, directory, *, stop_on_eof=False, graceful=False, label=None):
    name = label or Path(command[0]).stem
    creationflags = 0
    if graceful and os.name == 'nt':
        # Ctrl+Break targets a process group in the current console. CI can
        # start Python without a console even though its streams are redirected.
        console = ctypes.windll.kernel32
        if not console.GetConsoleCP() and not console.AllocConsole():
            raise ctypes.WinError()
        creationflags = subprocess.CREATE_NEW_PROCESS_GROUP
    with (directory / f'{name}.log').open('w+b') as log:
        with subprocess.Popen(command, cwd=directory, stdin=subprocess.PIPE,
                               stdout=log, stderr=subprocess.STDOUT,
                               creationflags=creationflags) as process:
            try:
                deadline = time.monotonic() + 15
                while time.monotonic() < deadline and process.poll() is None:
                    try:
                        with socket.create_connection((HOST, port), timeout=.2):
                            break
                    except OSError:
                        time.sleep(.05)
                else:
                    log.seek(0)
                    raise RuntimeError(f'{name} startup failed: {log.read().decode(errors="replace")}')
                try:
                    yield process
                except Exception as error:
                    log.seek(0)
                    detail = log.read().decode(errors='replace').strip()
                    if detail:
                        error.add_note(f'{name}: {detail[-1024:]}')
                    raise
                if process.poll() is not None:
                    raise RuntimeError(f'{name} exited during the measurement')
                if stop_on_eof:
                    process.stdin.close()
                if graceful:
                    stop_signal = signal.CTRL_BREAK_EVENT if os.name == 'nt' else signal.SIGTERM
                    process.send_signal(stop_signal)
                if (stop_on_eof or graceful) and process.wait(timeout=10):
                    raise RuntimeError(f'{name} could not stop cleanly')
            finally:
                if process.poll() is None:
                    process.terminate()


def file_digest(path):
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest()


def rule_networks(match_last):
    start = int(ipaddress.IPv4Address('198.18.0.0'))
    networks = [f'{ipaddress.IPv4Address(start + i)}/32' for i in range(10000)]
    index = len(networks) if match_last else 0
    networks.insert(index, f'{HOST}/32')
    return networks, index


def reserve_ports(names):
    with ExitStack() as reservations:
        ports = {}
        for name in names:
            listener = reservations.enter_context(socket.socket())
            listener.bind((HOST, 0))
            ports[name] = listener.getsockname()[1]
        return ports


def measure(engines, *, blocking_windows_io=False):
    # Keep the load generator in its own process. Rotate the first engine
    # every round so that the same server handles each client in every slot.
    results = {name: [] for name, _ in engines}
    handler = WindowsBlockingEcho if blocking_windows_io else Echo
    with socketserver.TCPServer((HOST, 0), handler) as target:
        thread = threading.Thread(target=target.serve_forever, daemon=True)
        thread.start()
        try:
            for index in range(220):
                start = index % len(engines)
                for name, port in engines[start:] + engines[:start]:
                    before = time.perf_counter_ns()
                    try:
                        proxy_round_trip(port, target.server_address[1],
                                         blocking_windows_io=blocking_windows_io)
                    except Exception as error:
                        error.add_note(f'{name}, connection {index + 1} of 220, listener port {port}')
                        raise
                    elapsed_us = (time.perf_counter_ns() - before) / 1000
                    if index >= 20:
                        results[name].append(elapsed_us)
        finally:
            target.shutdown()
            thread.join()
    return results


def summarize(results):
    return {
        name: {'n': len(times), 'median_us': statistics.median(times),
               'p95_us': sorted(times)[math.ceil(.95 * len(times)) - 1]}
        for name, times in results.items()
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dll', type=Path)
    parser.add_argument('mihomo', type=Path)
    parser.add_argument('--baseline-dll', type=Path,
                        help='Include a second, earlier DLL in the same measurement')
    parser.add_argument('--samples', type=Path, help='Write all timed round trips in microseconds to JSON')
    parser.add_argument('--match-last', action='store_true',
                        help='Place the matching rule after 10,000 unrelated IPv4 prefixes')
    parser.add_argument('--blocking-io', action='store_true',
                        help='Use Winsock I/O deadlines on blocking client and origin sockets')
    options = parser.parse_args()
    if options.blocking_io and os.name != 'nt':
        parser.error('Winsock I/O deadlines require Windows')
    dll, executable = options.dll.resolve(strict=True), options.mihomo.resolve(strict=True)
    libraries = {'ArcadiaPlus/Corduit': dll}
    if options.baseline_dll:
        baseline = options.baseline_dll.resolve(strict=True)
        if baseline.samefile(dll):
            parser.error('The baseline must be a different DLL')
        libraries['Baseline'] = baseline
    version = subprocess.check_output([str(executable), '-v'], text=True).splitlines()[0]
    networks, match_index = rule_networks(options.match_last)
    with tempfile.TemporaryDirectory(prefix='arcadia-loopback-') as temp:
        ports = reserve_ports([*libraries, 'Mihomo'])
        with ExitStack() as running:
            for name, path in libraries.items():
                running.enter_context(corduit(path, ports[name], networks))
            running.enter_context(mihomo(executable, ports['Mihomo'], networks, Path(temp)))
            with ProcessPoolExecutor(1, mp_context=multiprocessing.get_context('spawn')) as client:
                samples = client.submit(measure, list(ports.items()),
                                        blocking_windows_io=options.blocking_io).result()
    report = {'round_trip': summarize(samples), 'matched_rule': match_index + 1, 'mihomo_version': version,
              'socket_io': 'Winsock blocking with I/O deadlines' if options.blocking_io else 'Python timeout sockets',
              'dll_sha256': file_digest(dll), 'mihomo_sha256': file_digest(executable)}
    if options.baseline_dll:
        report['baseline_sha256'] = file_digest(baseline)
    if options.samples:
        options.samples.write_text(json.dumps({**report, 'samples_us': samples}, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))


if __name__ == '__main__':
    main()
