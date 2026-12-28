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


def measure_case(executables, directory, networks, *, blocking_windows_io=False):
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
        latency = measure(list(ports.items()), blocking_windows_io=blocking_windows_io)
        memory = working_sets(processes)
    return {name: {**stats, **memory[name]} for name, stats in summarize(latency).items()}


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
        'socket_io': 'Winsock blocking with I/O deadlines' if args.blocking_io else 'Python timeout sockets',
        'workload': 'Mixed port, 10,001 IP-CIDR rules, 20 warm-up and 200 timed 256-byte SOCKS5 echoes per process',
        'binaries': {
            name: {'version': subprocess.check_output(
                [binary, version_flags.get(name, '--version')], text=True, timeout=15,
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
            for run in range(len(order) * (2 if len(order) == 2 else 1)):
                directory = Path(root) / f'{index}-{run}'
                directory.mkdir()
                offset = run % len(order)
                start_order = order[offset:] + order[:offset]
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
