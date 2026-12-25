"""Measure fresh Windows standalone cores on the same SOCKS5 and CIDR workload."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile

from benchmark_proxy_latency import (
    clash_config, file_digest, listening_process, measure, mihomo, reserve_ports,
    rule_networks, summarize,
)
from benchmark_windows_memory import working_sets


def measure_case(executables, directory, networks, *, blocking_windows_io=False):
    ports = reserve_ports(executables)
    with ExitStack() as stack:
        processes = {}
        for name, executable in executables.items():
            port = ports[name]
            if name == 'mihomo':
                process = mihomo(executable, port, networks, directory)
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
        latency = measure(list(ports.items()), blocking_windows_io=blocking_windows_io)
        memory = working_sets(processes)
    return {name: {**stats, **memory[name]} for name, stats in summarize(latency).items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('arcadia', 'concord', 'mihomo'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--baseline', type=Path, help='Archived Arcadia executable for paired comparison')
    parser.add_argument('--blocking-io', action='store_true',
                        help='Use Winsock I/O deadlines on blocking client and origin sockets')
    parser.add_argument('--samples', type=Path, required=True)
    args = parser.parse_args()
    if platform.system() != 'Windows':
        parser.error('Windows working-set measurements require Windows')
    executables = {name: getattr(args, name).resolve(strict=True)
                   for name in ('arcadia', 'concord', 'mihomo')}
    if args.baseline:
        executables['baseline'] = args.baseline.resolve(strict=True)
    report = {
        'host': platform.platform(),
        'socket_io': 'Winsock blocking with I/O deadlines' if args.blocking_io else 'Python timeout sockets',
        'workload': 'Mixed port, 10,001 IP-CIDR rules, 20 warm-up and 200 timed 256-byte SOCKS5 echoes per process',
        'binaries': {
            name: {'version': subprocess.check_output(
                [binary, '-v' if name == 'mihomo' else '--version'], text=True, timeout=15,
            ).strip(), 'sha256': file_digest(binary)}
            for name, binary in executables.items()
        },
        'cases': [],
    }
    order = tuple(executables)
    with tempfile.TemporaryDirectory(prefix='arcadia-core-comparison-') as root:
        for match_last in (False, True):
            networks, index = rule_networks(match_last)
            samples = []
            for run in range(len(order)):
                directory = Path(root) / f'{index}-{run}'
                directory.mkdir()
                start_order = order[run:] + order[:run] if args.baseline else order
                samples.append(measure_case({name: executables[name] for name in start_order},
                                            directory, networks,
                                            blocking_windows_io=args.blocking_io))
            metrics = ('median_us', 'p95_us', 'idle_bytes', 'peak_bytes')
            result = {name: {metric: statistics.median(row[name][metric] for row in samples)
                             for metric in metrics} for name in executables}
            report['cases'].append({'matched_rule': index + 1, 'medians': result, 'samples': samples})
            print(json.dumps(report['cases'][-1]), flush=True)
    args.samples.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
