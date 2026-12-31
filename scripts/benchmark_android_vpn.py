#!/usr/bin/env python3
"""Measure cold launch, dashboard and ordinary VPN RSS on a prepared emulator.

Use an isolated userdebug AVD with a Release APK, an active test profile, VPN
consent already granted and Home selected. This force-stops only ArcadiaPlus,
keeps its data and never grants permissions or installs applications. Screen
contents, IPs and the profile are not written to the report.
"""

import argparse
from collections import Counter
from contextlib import ExitStack
from datetime import datetime, timezone
import ipaddress
import json
from pathlib import Path
import re
import statistics
import struct
import time
from xml.etree import ElementTree
import zipfile

from verify_android_device import dns_wire_counters, installed_apk_path, require_wire_emulator, run, verify_apk, vpn_network

PACKAGE = "com.blueokanna.arcadiaplus"
PROCESS_BUDGET_BYTES = 300_000_000
MEMORY_STAGES = ("dashboard_kib", "connected_kib", "disconnected_kib")
SOURCES = {"CheckIP", "IPQuery", "ipify", "IP.SB"}
LABELS = {
    "stopped": {"Stopped", "已停止"},
    "running": {"Running", "运行中", "執行中"},
    "start": {"Start Service", "启动服务", "啟動服務"},
    "stop": {"Stop Service", "停止服务", "停止服務"},
}


def address_label(text):
    # Recognize the historical prefixed labels and current unprefixed addresses.
    if text.startswith("IPv6  ") and re.fullmatch(r"[0-9a-fA-F:.]{12}…[0-9a-fA-F:.]{4}", text[6:]):
        return ":" in text[6:18]
    family = int(text[3]) if text.startswith(("IPv4  ", "IPv6  ")) else None
    try:
        address = ipaddress.ip_address(text if family is None else text[6:])
        return family is None or address.version == family
    except ValueError:
        return False


def controls(xml):
    """Return only known labels belonging to this app, ignoring other windows."""
    if "</hierarchy>" not in xml:
        return {}
    root = ElementTree.fromstring(xml[:xml.index("</hierarchy>") + len("</hierarchy>")])
    result = {}
    for node in root.iter("node"):
        if node.get("package") != PACKAGE:
            continue
        text = node.get("content-desc") or node.get("text") or ""
        # Flutter can merge the engine title, status, hint and live readings.
        # Never use a fragment of a merged label as a tappable control.
        lines = text.splitlines()
        if len(lines) > 1 and lines[0] in {"Corduit engine", "Corduit 内核", "Corduit 核心"}:
            for key in ("stopped", "running"):
                if lines[1] in LABELS[key]:
                    result[key] = None
        if address_label(text):
            result["address"] = None
        if text in SOURCES:
            result[text] = None
        for key, names in LABELS.items():
            if text not in names:
                continue
            # Flutter labels (including the source badge) may be disabled for
            # accessibility actions. Only tap enabled service controls.
            if key in ("start", "stop") and node.get("enabled") != "true":
                continue
            bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", node.get("bounds", ""))
            if bounds:
                x, y, right, bottom = map(int, bounds.groups())
                if right > x and bottom > y:
                    result[key] = ((x + right) // 2, (y + bottom) // 2)
    return result


def memory_kib(status):
    pairs = re.findall(r"^(VmRSS|VmHWM):[ \t]+(\d+) kB$", status, re.M)
    fields = {name: int(value) for name, value in pairs}
    if len(pairs) != 2 or not fields.get("VmHWM", 0) >= fields.get("VmRSS", 0) > 0:
        raise RuntimeError("Invalid RSS or high-water mark in process status")
    return fields


def peak_rss_bytes(sample):
    # A later /proc sample can be lower than the value seen while connected.
    stages = MEMORY_STAGES
    if "hidden_kib" in sample or "resumed_kib" in sample:
        stages += ("hidden_kib", "resumed_kib")
    return max(sample[stage]["VmHWM"] for stage in stages) * 1024


LIBRARIES = ('librust_lib_arcadiaplus.so', 'libflutter.so', 'libapp.so')


def library_offsets(apk):
    """Map direct APK file offsets, including alignment padding in local ZIP headers."""
    result = []
    with zipfile.ZipFile(apk) as archive, apk.open('rb') as stream:
        for entry in archive.infolist():
            name = Path(entry.filename).name
            if (entry.compress_type != zipfile.ZIP_STORED or name not in LIBRARIES
                    or not re.fullmatch(r'lib/[^/]+/[^/]+', entry.filename)):
                continue
            stream.seek(entry.header_offset + 26)
            start = entry.header_offset + 30 + sum(struct.unpack('<HH', stream.read(4)))
            result.append((start, start + entry.file_size, name))
    return result


def mapping_group(path, offset, installed, offsets):
    """Use only explicit kernel mapping labels. Never infer the owner of a heap allocation."""
    if path == installed:
        return next((name for start, stop, name in offsets if start <= offset < stop), 'other_apk')
    if path.startswith(installed + '!/'):
        name = Path(path).name
        return name if name in LIBRARIES else 'other_apk'
    if path.startswith(('[anon:dalvik-', '/dev/ashmem/dalvik-', '/memfd:dalvik-')):
        return 'dalvik'
    if path == '[heap]' or path.startswith(('[anon:scudo:', '[anon:libc_malloc', '[anon:jemalloc')):
        return 'native_heap'
    if path == '[stack]' or path.startswith(('[stack:', '[anon:stack_and_tls:')):
        return 'thread_stack'
    if path.startswith(('/system/', '/system_ext/', '/apex/', '/product/', '/vendor/')):
        return 'system_files'
    if not path or path.startswith('[anon:'):
        return 'other_anonymous'
    return 'other'


def mapped_memory(smaps, installed, offsets):
    """Summarize one process snapshot. Never persist addresses or mapping paths."""
    header = re.compile(r'^[0-9a-f]+-[0-9a-f]+ [-rwxps]{4} +([0-9a-f]+) +[0-9a-f:]+ +\d+ *(.*)$', re.M)
    fields = re.compile(r'^(Rss|Pss|Private_Clean|Private_Dirty|Shared_Clean|Shared_Dirty|Anonymous):\s+(\d+) kB$', re.M)
    blocks = list(header.finditer(smaps))
    totals, buckets, private = Counter(), Counter(), Counter()
    for i, block in enumerate(blocks):
        end = blocks[i + 1].start() if i + 1 < len(blocks) else len(smaps)
        pairs = fields.findall(smaps, block.end(), end)
        values = {k: int(v) for k, v in pairs}
        if len(values) != 7 or len(pairs) != 7 or values['Rss'] != sum(
                values[k] for k in ('Private_Clean', 'Private_Dirty', 'Shared_Clean', 'Shared_Dirty')):
            raise RuntimeError('Incomplete or inconsistent process mapping')
        totals.update(values)
        group = mapping_group(block[2], int(block[1], 16), installed, offsets)
        buckets[group] += values['Rss']
        private[group] += values['Private_Clean'] + values['Private_Dirty']
    if not totals['Rss'] or len(blocks) != smaps.count('Rss:'):
        raise RuntimeError('Missing or unreadable process mappings')
    return {'fields_kib': dict(totals), 'mapped_rss_kib': dict(buckets), 'mapped_private_kib': dict(private)}


class Dashboard:
    def __init__(self, serial):
        self.adb = ["adb", "-s", serial]
        require_wire_emulator(self.adb, "VPN benchmarking")

    def shell(self, *args):
        return run([*self.adb, "shell", *args], timeout=30).stdout.strip()

    def check_apk(self, apk):
        checksum = verify_apk(self.adb, PACKAGE, apk)
        if "DEBUGGABLE" in self.shell("dumpsys", "package", PACKAGE):
            raise RuntimeError("Use a Release APK for RSS measurements")
        return checksum

    def network(self, connected):
        state = self.shell("dumpsys", "connectivity")
        if not connected and "Current Networks:" in state and "VPN CONNECTED" not in state:
            return None
        network = vpn_network(state, PACKAGE)
        if connected and network is not None:
            return network
        raise RuntimeError("Unexpected Android VPN state or owner")

    def wait(self, key, *, tap=False, required=True):
        deadline = time.monotonic() + 28
        while time.monotonic() < deadline:
            xml = run([*self.adb, "exec-out", "uiautomator", "dump", "/dev/tty"], timeout=12).stdout
            view = controls(xml)
            if key in ("address", "source"):
                sources = SOURCES.intersection(view)
                if "address" in view and len(sources) == 1:
                    return sources.pop() if key == "source" else "CheckIP" in view
            elif key in view:
                if tap:
                    self.shell("input", "tap", *view[key])
                return
        if not required:
            return None if key == "source" else False
        raise RuntimeError(f"Timed out waiting for dashboard control {key}")

    def sample(self, pid):
        if not pid.isdigit() or pid != self.shell("pidof", PACKAGE):
            raise RuntimeError("Application process changed during a run")
        usage = memory_kib(self.shell("su", "0", "cat", f"/proc/{pid}/status"))
        if pid != self.shell("pidof", PACKAGE):
            raise RuntimeError("Application process changed while reading status")
        return usage

    def mappings(self, pid, apk):
        if not pid.isdigit() or pid != self.shell('pidof', PACKAGE):
            raise RuntimeError('Application process changed before reading smaps')
        installed = installed_apk_path(self.adb, PACKAGE)
        data = self.shell('su', '0', 'cat', f'/proc/{pid}/smaps')
        if pid != self.shell('pidof', PACKAGE):
            raise RuntimeError('Application process changed while reading smaps')
        return mapped_memory(data, installed, library_offsets(apk))

    def require_no_root_capture(self):
        for binary, table in (("iptables", "nat"), ("iptables", "filter"), ("ip6tables", "filter")):
            rules = self.shell("su", "0", binary, "-t", table, "-S")
            if "-P OUTPUT " not in rules or any(tag in rules for tag in ("ARCPLUS_", "AP_DNS_", "AP_COUNT_")):
                raise RuntimeError("Stop Root capture and remove leftover DNS counters before benchmarking")

    def check_hidden_vpn(self, pid, network):
        self.shell("input", "keyevent", "KEYCODE_HOME")
        deadline = time.monotonic() + 10
        while True:
            focus = self.shell("dumpsys", "window")
            window = re.search(r"mCurrentFocus=Window\{([^}\n]+)\}", focus)
            if window and PACKAGE not in window[1]:
                break
            if time.monotonic() >= deadline:
                raise RuntimeError("Dashboard did not lose focus")
            time.sleep(.25)
        # A VpnService remains a foreground process after Home. Android rejects
        # background trims here and can also reject a weaker running trim.
        time.sleep(3)
        hidden = self.sample(pid)
        if self.network(True) != network:
            raise RuntimeError("VPN changed while the dashboard was hidden")
        self.shell("am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
        self.wait("running")
        resumed = self.sample(pid)
        if self.network(True) != network:
            raise RuntimeError("VPN changed on return to the dashboard")
        return {"hidden_kib": hidden, "resumed_kib": resumed}

    def measure(self, wire, *, smaps_apk=None, trim_memory=False):
        self.network(False)
        self.require_no_root_capture()
        self.shell("am", "force-stop", PACKAGE)
        with ExitStack() as stack:
            counters = dns_wire_counters(stack, self.adb) if wire else None
            launch = self.shell("am", "start", "-W", "-n", PACKAGE + "/.MainActivity")
            total = re.search(r"^TotalTime:\s*(\d+)$", launch, re.M)
            if not total or "Status: ok" not in launch or "LaunchState: COLD" not in launch:
                raise RuntimeError("Expected a successful cold launch")
            pid = self.shell("pidof", PACKAGE)
            if trim_memory:
                self.shell("am", "send-trim-memory", PACKAGE, "RUNNING_LOW")
            self.wait("stopped")
            source = self.wait("source", required=wire)
            result = {
                "pid": int(pid),
                "total_time_ms": int(total[1]),
                "stopped_source": source,
                "stopped_checkip": source == "CheckIP",
                "dashboard_kib": self.sample(pid),
            }
            self.network(False)
            if smaps_apk is not None:
                result['dashboard_smaps'] = self.mappings(pid, smaps_apk)
            if counters:
                totals = counters()
                if any(any(counts.values()) for counts in totals.values()):
                    raise RuntimeError(f"Plaintext DNS on the stopped dashboard: {totals}")
                result["stopped_dns_wire"] = totals
        try:
            if trim_memory:
                self.shell("am", "send-trim-memory", PACKAGE, "RUNNING_CRITICAL")
            self.wait("start", tap=True)
            self.wait("running")
            network = self.network(True)
            result["vpn_source"] = self.wait("source", required=False)
            result["vpn_checkip"] = result["vpn_source"] == "CheckIP"
            result["connected_kib"] = self.sample(pid)
            if smaps_apk is not None:
                result['connected_smaps'] = self.mappings(pid, smaps_apk)
            if self.network(True) != network:
                raise RuntimeError("VPN reconnected during measurement")
            result["vpn_network"] = network
            if trim_memory:
                result.update(self.check_hidden_vpn(pid, network))
            self.wait("stop", tap=True)
            self.wait("stopped")
            self.network(False)
        except BaseException:
            # A failed UI check can leave this test's VpnService running.
            # Never kill a Root listener with active redirects.
            self.require_no_root_capture()
            self.shell("am", "force-stop", PACKAGE)
            raise
        time.sleep(2)
        result["disconnected_kib"] = self.sample(pid)
        result["peak_rss_bytes"] = peak_rss_bytes(result)
        result["within_budget"] = result["peak_rss_bytes"] <= PROCESS_BUDGET_BYTES
        if smaps_apk is not None:
            result['disconnected_smaps'] = self.mappings(pid, smaps_apk)
        self.network(False)
        self.require_no_root_capture()
        return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--apk", type=Path, required=True, help="Already installed Release APK")
    parser.add_argument("--rounds", type=int, choices=range(1, 11), default=3)
    extra = parser.add_mutually_exclusive_group()
    extra.add_argument("--dns-wire", action="store_true", help="Also check TCP/UDP 53 traffic and selected names during cold launch")
    extra.add_argument("--smaps", action="store_true", help="Read memory mappings in a separate profiling run")
    extra.add_argument("--trim-memory", action="store_true", help="Send memory warnings at launch and before VPN start, then verify the same process and VPN on resume")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    dashboard = Dashboard(args.serial)
    report = {"package": PACKAGE, "apk_sha256": dashboard.check_apk(args.apk),
              "utc": datetime.now(timezone.utc).isoformat(), "budget_bytes": PROCESS_BUDGET_BYTES, "samples": []}
    if args.trim_memory:
        mem = re.search(r"^MemTotal:\s+(\d+) kB$", dashboard.shell("cat", "/proc/meminfo"), re.M)
        if not mem or not int(mem[1]):
            raise RuntimeError("Cannot read the guest memory size")
        report.update(guest_memory_kib=int(mem[1]), heap_growth_limit=dashboard.shell("getprop", "dalvik.vm.heapgrowthlimit"),
                      trim_levels=["RUNNING_LOW", "RUNNING_CRITICAL"])
    samples = report["samples"]
    for _ in range(args.rounds):
        samples.append(dashboard.measure(args.dns_wire, smaps_apk=args.apk if args.smaps else None,
                                         trim_memory=args.trim_memory))
    if dashboard.check_apk(args.apk) != report["apk_sha256"]:
        raise RuntimeError("The installed APK changed during measurement")
    report["max_peak_rss_bytes"] = max(row["peak_rss_bytes"] for row in samples)
    report["runs_over_budget"] = sum(not row["within_budget"] for row in samples)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print("Median cold launch (ms)", statistics.median(row["total_time_ms"] for row in samples))
    print("Maximum process peak (bytes)", report["max_peak_rss_bytes"], "runs over budget", report["runs_over_budget"])
    for stage in MEMORY_STAGES:
        print(stage, {key: round(statistics.median(row[stage][key] for row in samples) / 1024, 1)
                      for key in ("VmRSS", "VmHWM")}, "MiB")


if __name__ == "__main__":
    main()
