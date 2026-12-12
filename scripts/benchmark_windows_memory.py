"""Measure Windows working sets for two fresh proxy core processes on identical loopback traffic."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import shutil
import statistics
import subprocess
import tempfile
import time

from benchmark_proxy_latency import (
    corduit_config, file_digest, listening_process, measure, mihomo, reserve_ports, rule_networks,
)


def working_sets(processes):
    ids = ','.join(str(process.pid) for process in processes.values())
    command = (f'Get-Process -Id {ids} -ErrorAction Stop | '
               'Select-Object Id,WorkingSet64,PeakWorkingSet64 | ConvertTo-Json -Compress')
    records = json.loads(subprocess.check_output(['powershell.exe', '-NoProfile', '-Command', command]))
    by_id = {row['Id']: row for row in records}
    return {name: {'idle_bytes': by_id[process.pid]['WorkingSet64'],
                   'peak_bytes': by_id[process.pid]['PeakWorkingSet64']}
            for name, process in processes.items()}


def run_pair(host, executable, directory, networks, reverse):
    names = ['ArcadiaPlus/Corduit', 'Mihomo']
    if reverse:
        names.reverse()
    ports = reserve_ports(names)
    with ExitStack() as stack:
        processes = {}
        for name, port in ports.items():
            if name == 'Mihomo':
                context = mihomo(executable, port, networks, directory)
            else:
                arguments = {'config_json': json.dumps(corduit_config(port, networks))}
                (directory / 'initialize.json').write_text(json.dumps(arguments), encoding='utf-8')
                context = listening_process([host], port, directory, stop_on_eof=True)
            processes[name] = stack.enter_context(context)
        # The Python client and echo server have their own process, outside both working sets.
        measure(list(ports.items()))
        time.sleep(5)
        return working_sets(processes)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dll', type=Path)
    parser.add_argument('mihomo', type=Path)
    parser.add_argument('--samples', type=Path, required=True)
    options = parser.parse_args()
    dll, executable = options.dll.resolve(strict=True), options.mihomo.resolve(strict=True)
    networks, index = rule_networks(match_last=True)
    source = Path(__file__).with_name('benchmark_corduit_host.rs')
    runs = []
    with tempfile.TemporaryDirectory(prefix='arcadia-memory-') as temp:
        root = Path(temp)
        host = root / 'corduit-host.exe'
        shutil.copyfile(dll, root / 'rust_lib_arcadiaplus.dll')
        subprocess.run(['rustc', '--edition=2024', '-O', source, '-o', host], check=True)
        for i in range(3):
            directory = root / str(i)
            directory.mkdir()
            runs.append(run_pair(host, executable, directory, networks, reverse=i % 2))
    medians = {name: {metric: statistics.median(row[name][metric] for row in runs)
                      for metric in metrics} for name, metrics in runs[0].items()}
    report = {'working_set': medians, 'runs': runs, 'matched_rule': index + 1,
              'rustc': subprocess.check_output(['rustc', '-V'], text=True).strip(),
              'dll_sha256': file_digest(dll), 'mihomo_sha256': file_digest(executable)}
    options.samples.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))


if __name__ == '__main__':
    main()
