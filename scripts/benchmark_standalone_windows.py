"""Measure fresh or established SOCKS5 connections through Windows standalone cores."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import platform
import socket
import socketserver
import statistics
import subprocess
import tempfile
import threading
import time

from benchmark_proxy_latency import (
    HOST, PAYLOAD, clash_config, connect_socks5, file_digest, listening_process, measure,
    mihomo, read_exact, reserve_ports, rule_networks, summarize, windows_io_timeout,
)
from benchmark_windows_memory import working_sets


def sing_box_config(port, networks):
    # Use a separate rule for every CIDR. Combining them into one list changes
    # the workload and removes the first-match versus last-match distinction.
    return {
        'log': {'disabled': True},
        'inbounds': [{'type': 'mixed', 'listen': '127.0.0.1', 'listen_port': port}],
        'outbounds': [{'type': 'direct', 'tag': 'direct'}],
        'route': {'rules': [
            {'ip_cidr': [cidr], 'action': 'route', 'outbound': 'direct'} for cidr in networks
        ] + [{'action': 'reject'}]},
    }


# Each phase uses the same established connection. Counts exclude warmups.
PHASES = ((256, 40, 400), (65536, 32, 512))


class VerifiedEcho(socketserver.BaseRequestHandler):
    def handle(self):
        windows_io_timeout(self.request)
        self.request.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        for size, warmup, count in PHASES:
            expected = PAYLOAD * (size // len(PAYLOAD))
            for _ in range(warmup + count):
                block = read_exact(self.request, size)
                if block != expected:
                    raise ValueError('Unexpected payload at echo server')
                self.request.sendall(block)


def timed_echoes(client, size, warmup, count):
    data = PAYLOAD * (size // len(PAYLOAD))
    times = []
    for i in range(warmup + count):
        if i == warmup:
            start = time.perf_counter_ns()
        before = time.perf_counter_ns()
        client.sendall(data)
        reply = read_exact(client, size)
        duration = time.perf_counter_ns() - before
        if reply != data:
            raise ValueError('Unexpected echo payload')
        if i >= warmup:
            times.append(duration)
    elapsed = time.perf_counter_ns() - start
    # Count one verified payload per round trip, including client-side checks.
    return {'n': count, 'medianUs': statistics.median(times) / 1000,
            'p95Us': sorted(times)[(95 * count + 99) // 100 - 1] / 1000,
            'elapsedNs': elapsed, 'verifiedMiBPerSecond': size * count * 1e9 / (1048576 * elapsed)}


def established_echoes(ports):
    results = {}
    with socketserver.TCPServer((HOST, 0), VerifiedEcho) as target:
        thread = threading.Thread(target=target.serve_forever, args=(.05,), daemon=True)
        thread.start()
        try:
            for name, port in ports.items():
                with socket.create_connection((HOST, port)) as client:
                    windows_io_timeout(client)
                    connect_socks5(client, target.server_address[1])
                    results[name] = {str(size): timed_echoes(client, size, warmup, count)
                                     for size, warmup, count in PHASES}
        finally:
            target.shutdown()
            thread.join()
    return results


def measure_case(executables, directory, networks, *, blocking_windows_io=False, established=False):
    ports = reserve_ports(executables)
    with ExitStack() as stack:
        processes = {}
        for name, executable in executables.items():
            port = ports[name]
            if name == 'mihomo':
                process = mihomo(executable, port, networks, directory)
            elif name == 'sing-box':
                config = directory / 'sing-box.json'
                config.write_text(json.dumps(sing_box_config(port, networks)), encoding='utf-8')
                process = listening_process([executable, 'run', '-c', config], port, directory)
            else:
                profile = clash_config(port, networks)
                config = directory / f'{name}.json'
                # Arcadia does not collect process metadata for this rule set.
                if name != 'concord':
                    del profile['find-process-mode']
                config.write_text(json.dumps(profile), encoding='utf-8')
                if name == 'concord':
                    command = [executable, 'run', '-c', config, '-d', directory / 'concord-home']
                else:
                    command = [executable, '--config', config]
                process = listening_process(command, port, directory, graceful=name != 'concord',
                                            label=name)
            processes[name] = stack.enter_context(process)
        if established:
            latency = established_echoes(ports)
        else:
            latency = summarize(measure(list(ports.items()), blocking_windows_io=blocking_windows_io))
        memory = working_sets(processes)
    return {name: {**stats, **memory[name]} for name, stats in latency.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('arcadia', type=Path)
    parser.add_argument('concord', type=Path, nargs='?')
    parser.add_argument('mihomo', type=Path, nargs='?')
    parser.add_argument('--mihomo', type=Path, dest='mihomo_path',
                        help='Include Mihomo when the positional Concord path is omitted')
    parser.add_argument('--sing-box', type=Path, help='Include a local sing-box executable')
    parser.add_argument('--baseline', type=Path, help='Archived Arcadia executable for paired comparison')
    parser.add_argument('--blocking-io', action='store_true',
                        help='Use Winsock I/O deadlines on blocking client and origin sockets')
    parser.add_argument('--established', action='store_true',
                        help='Reuse one connection per core after the last rule matches. Implies --blocking-io.')
    parser.add_argument('--samples', type=Path, required=True)
    args = parser.parse_args()
    if platform.system() != 'Windows':
        parser.error('Windows working-set measurements require Windows')
    if args.mihomo and args.mihomo_path:
        parser.error('Provide only one Mihomo path')
    executables = {name: path.resolve(strict=True) for name, path in (
        ('arcadia', args.arcadia), ('concord', args.concord), ('mihomo', args.mihomo or args.mihomo_path),
        ('sing-box', args.sing_box),
    ) if path is not None}
    if args.baseline:
        executables['baseline'] = args.baseline.resolve(strict=True)
    if len(set(executables.values())) != len(executables) or len(executables) < 2:
        parser.error('Provide at least two distinct core executables')
    version_flags = {'mihomo': '-v', 'sing-box': 'version'}
    report = {
        'host': platform.platform(),
        'socket_io': 'Winsock blocking with I/O deadlines' if args.blocking_io or args.established else 'Python timeout sockets',
        'workload': 'Mixed port, 10,001 IP-CIDR rules, 20 warm-up and 200 timed 256-byte SOCKS5 echoes per process',
        'binaries': {
            name: {'version': subprocess.check_output(
                [binary, version_flags.get(name, '--version')], text=True, timeout=15,
            ).strip(), 'sha256': file_digest(binary)}
            for name, binary in executables.items()
        },
        'cases': [],
    }
    if args.established:
        report['workload'] = ('10,001 IP-CIDR rules, last rule matches. Per connection, 40 warmups and '
                              '400 timed 256-byte echoes, then 32 warmups and 512 timed 64 KiB echoes. '
                              'One payload per round trip, verified at both endpoints.')
    order = tuple(executables)
    matches = (True,) if args.established else (False, True)
    with tempfile.TemporaryDirectory(prefix='arcadia-core-comparison-') as root:
        for match_last in matches:
            networks, index = rule_networks(match_last)
            samples = []
            for run in range(len(order) * (2 if len(order) == 2 else 1)):
                directory = Path(root) / f'{index}-{run}'
                directory.mkdir()
                offset = run % len(order)
                start_order = order[offset:] + order[:offset]
                samples.append(measure_case({name: executables[name] for name in start_order},
                                            directory, networks,
                                            blocking_windows_io=args.blocking_io, established=args.established))
            if args.established:
                result = {name: {
                    'smallEchoP95Us': statistics.median(row[name]['256']['p95Us'] for row in samples),
                    'largeEchoMiBPerSecond': statistics.median(row[name]['65536']['verifiedMiBPerSecond'] for row in samples),
                    'peakBytes': statistics.median(row[name]['peak_bytes'] for row in samples),
                } for name in executables}
            else:
                metrics = ('median_us', 'p95_us', 'idle_bytes', 'peak_bytes')
                result = {name: {metric: statistics.median(row[name][metric] for row in samples)
                                 for metric in metrics} for name in executables}
            report['cases'].append({'matched_rule': index + 1, 'medians': result, 'samples': samples})
            print(json.dumps(report['cases'][-1]), flush=True)
    args.samples.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
