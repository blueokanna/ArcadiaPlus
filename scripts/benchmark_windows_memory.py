"""Measure Windows working sets for two fresh proxy core processes on identical loopback traffic."""

import argparse
from contextlib import ExitStack
import ctypes
from ctypes import wintypes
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


class ProcessMemoryCounters(ctypes.Structure):
    _fields_ = [('cb', wintypes.DWORD), ('PageFaultCount', wintypes.DWORD),
                ('PeakWorkingSetSize', ctypes.c_size_t), ('WorkingSetSize', ctypes.c_size_t),
                ('quota_and_pagefile', ctypes.c_size_t * 6)]


def working_sets(processes):
    # Read the counters immediately after the workload. Starting PowerShell at
    # this point adds memory pressure and delays the snapshot on a busy host.
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    query = kernel.K32GetProcessMemoryInfo
    query.argtypes = [wintypes.HANDLE, ctypes.POINTER(ProcessMemoryCounters), wintypes.DWORD]
    query.restype = wintypes.BOOL
    result = {}
    for name, process in processes.items():
        if process.poll() is not None:
            raise RuntimeError(f'{name} exited before memory sampling')
        handle = kernel.OpenProcess(0x1000, False, process.pid)  # PROCESS_QUERY_LIMITED_INFORMATION
        if not handle:
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            counters = ProcessMemoryCounters(ctypes.sizeof(ProcessMemoryCounters))
            if not query(handle, ctypes.byref(counters), counters.cb):
                raise ctypes.WinError(ctypes.get_last_error())
            result[name] = {'idle_bytes': counters.WorkingSetSize, 'peak_bytes': counters.PeakWorkingSetSize}
        finally:
            kernel.CloseHandle(handle)
    return result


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
