#!/usr/bin/env python3
"""Verify the running Android VPN from a separate, ordinary application UID.

Requires Android SDK build-tools 35+ and a JDK on PATH. This does not start,
stop, reinstall, or change ArcadiaPlus. The temporary probe checks Android's
active VPN and DNS address before making requests with platform TLS validation.
Optional exit checks compare both families with known addresses and omit the
observed addresses from the report.
Use --local-route with android_vpn_fixture.py to verify routing offline.
Use --lan-discovery on an isolated userdebug emulator for UDP route checks.
On a userdebug emulator only, --dns-wire counts TCP/UDP packets addressed to
port 53 outside the VPN and checks selected plaintext names separately.
"""

import argparse
from contextlib import ExitStack
from datetime import datetime, timezone
import errno
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import selectors
import shutil
import socket
import subprocess
import sys
import threading
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PROBE = "com.blueokanna.arcadiaplus.validationprobe"
COMPONENT = PROBE + "/org.arcadia.validation.NetworkProbe"
WIRE_NAMES = (
    "vpn-dns-check.test", "failed-vpn-check.test", "resolver.private.example",
    "checkip.com", "api.ipquery.io", "api.ipify.org", "api6.ipify.org",
    "api-ipv4.ip.sb", "api-ipv6.ip.sb",
    "api.github.com", "github.com", "release-assets.githubusercontent.com",
)
WIRE_TOTALS = ("tcp_53_packets", "udp_53_packets")
DISCOVERY_TARGETS = {
    '224.0.0.167': 53317, '224.0.0.251': 5353, '224.0.0.252': 5355,
    '239.255.255.250': 1900, '255.255.255.255': 53317,
}


def run(command, timeout=90, check=True):
    result = subprocess.run([str(part) for part in command], capture_output=True,
                            encoding="utf-8", errors="replace", timeout=timeout)
    if check and result.returncode:
        raise RuntimeError(f"{Path(str(command[0])).name} failed: {result.stderr.strip() or result.stdout.strip()}")
    return result


def installed_apk_path(adb, package):
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+", package):
        raise ValueError("Invalid Android package ID")
    path = run(adb + ["shell", "pm", "path", package]).stdout.strip()
    if not re.fullmatch(r"package:/data/app/[a-zA-Z0-9_+~.=/\-]+/base.apk", path):
        raise RuntimeError("Expected one installed base APK without splits")
    return path.removeprefix("package:")


def installed_apk_sha256(adb, package):
    """Identify a standalone APK without recording its device-specific path."""
    result = run(adb + ["shell", "sha256sum", installed_apk_path(adb, package)]).stdout
    digest = result.partition(" ")[0]
    if not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise RuntimeError("Unable to identify the installed APK")
    return digest


def verify_apk(adb, package, apk):
    with apk.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if installed_apk_sha256(adb, package) != digest:
        raise RuntimeError("The installed APK differs from --apk")
    return digest


def vpn_network(state, package):
    """Identify the active network even when a reconnect keeps the same VPN owner."""
    pattern = r"network\{(\d+)\}[^\r\n]*VPN CONNECTED[^\r\n]*VPN:" + re.escape(package) + r"(?:\}|\s|,)"
    matches = re.findall(pattern, state)
    return matches[0] if len(matches) == 1 else None


def fixture_ip(value):
    address = ipaddress.IPv4Address(value)
    if (address not in ipaddress.ip_network('198.18.0.0/16') or
            (int(address) & 65535) in (0, 1, 2, 244)):
        raise ValueError('Expected a lease in the fixture Fake-IP pool')
    return str(address)


def fake_ip_evidence(output, network, rounds, previous):
    """Require the retained TCP challenge before either DNS query."""
    lines = output.splitlines()
    vpn = [line for line in lines if line.startswith('VPN ')]
    addresses = re.findall(r'^FAKE-IP address=([0-9.]+) domain=handover\.example\.org OK$', output, re.M)
    if (len(addresses) != rounds or len(set(addresses)) != 1 or len(vpn) != rounds + 1 or
            len(set(vpn)) != 1 or not re.fullmatch(rf'VPN uid=\d+ network={re.escape(network)} interface=\S+ OK', vpn[0])):
        return None
    try:
        address = fixture_ip(addresses[0])
    except ValueError:
        return None
    if previous != 'new' and previous != address:
        return None
    expected = [vpn[0]]
    echo = f'TCP host={address} result=ViaRule OK'
    for index in range(1, rounds + 1):
        expected.append(f'ROUND {index}')
        if index > 1 or previous != 'new':
            expected.extend([echo, f'RETAINED address={address} OK'])
        expected.extend([
            'DNS UDP server=198.18.0.2 host=handover.example.org rcode=0 OK',
            'DNS TCP server=198.18.0.2 host=handover.example.org rcode=0 OK',
            echo, f'FAKE-IP address={address} domain=handover.example.org OK',
            'TCP host=192.0.2.7 result=ViaRule OK', 'TCP host=2001:db8::7 result=ViaRule OK',
            'TCP host=198.51.100.77 result=EOF OK', vpn[0],
        ])
    expected.append('RESULT failures=0')
    actual = [line.replace('host=198.51.100.77 result=RST OK', 'host=198.51.100.77 result=EOF OK')
              for line in lines[lines.index(vpn[0]):]]
    return address if actual == expected else None


def discovery_interface(name):
    return (re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]{0,14}', name) is not None and
            name != 'lo' and not name.startswith(('tun', 'dummy')))


def default_ipv4_interfaces(routes):
    """Keep only interface names. Android may have multiple active routing tables."""
    names = set()
    for line in routes.splitlines():
        fields = line.split()
        if fields[:1] != ['default'] or 'dev' not in fields or 'linkdown' in fields:
            continue
        i = fields.index('dev') + 1
        if i < len(fields) and discovery_interface(fields[i]):
            names.add(fields[i])
    return sorted(names)


def complete_discovery_probe(output, network, rounds, interface=None):
    """Require both VPN defaults and every discovery exception on the same VPN."""
    lines = output.splitlines()
    vpn = next((line for line in lines if line.startswith('VPN ')), '')
    match = re.fullmatch(rf'VPN uid=\d+ network={re.escape(network)} interface=(\S+) OK', vpn)
    if not match:
        return False
    expected = [vpn]
    for i in range(1, rounds + 1):
        expected.extend([f'ROUND {i}', 'ROUTE 192.0.2.7 captured OK', 'ROUTE 2001:db8::7 captured OK',
                         'ROUTE ff02::fb excluded OK'])
        for target in DISCOVERY_TARGETS:
            expected.append(f'ROUTE {target} excluded sent=physical OK')
        expected.append(vpn)
    expected.append('RESULT failures=0')
    actual = []
    for line in lines[lines.index(vpn):]:
        if ' sent=' in line:
            prefix, _, result = line.partition(' sent=')
            iface = result.removesuffix(' OK')
            if iface == result or not discovery_interface(iface) or iface == match[1]:
                return False
            if interface is not None and iface != interface:
                return False
            line = prefix + ' sent=physical OK'
        actual.append(line)
    return actual == expected


def complete_dns_probe(output, network, rounds, guard_port=None):
    """Require a complete matrix of answers for each round on one VPN."""
    lines = output.splitlines()
    checks = [line for line in lines if line.startswith('VPN ')]
    if len(checks) != rounds + 1 or len(set(checks)) != 1 or not re.fullmatch(
            rf'VPN uid=\d+ network={re.escape(network)} interface=\S+ OK', checks[0]):
        return False
    expected = {f'DNS {transport} server={server} host={name} rcode={code} OK'
                for transport in ('TCP', 'UDP') for server in ('10.0.2.2', 'fd00::53')
                for name, code in (('vpn-dns-check.test', 0), ('failed-vpn-check.test', 2))}
    parts = re.split(r'(?m)^ROUND ', output)
    if len(parts) != rounds + 1 or checks[0] not in parts[0].splitlines():
        return False
    for index, part in enumerate(parts[1:], 1):
        rows = part.splitlines()
        answers = [line for line in rows if line.startswith('DNS ')]
        if (not rows or rows[0] != str(index) or checks[0] not in rows or
                len(answers) != len(expected) or set(answers) != expected):
            return False
        if guard_port is not None:
            # NetworkProbe emits "closed" only for TCP 853 after the marker
            # was written. Errors before write and all UDP failures are fatal.
            markers = [re.sub(r'^GUARD TCP port=853 closed .+$', 'GUARD TCP port=853 sent', row)
                       for row in rows if row.startswith('GUARD ')]
            sent = {f'GUARD {proto} port={port} sent' for proto in ('TCP', 'UDP')
                    for port in (guard_port, 853)}
            if len(sent) != 4 or len(markers) != 4 or set(markers) != sent:
                return False
    return lines[-1] == 'RESULT failures=0'


def newest(directory, pattern):
    candidates = [p for p in directory.glob(pattern) if p.is_dir()]
    if not candidates:
        raise RuntimeError(f"No {pattern} found in {directory}")
    return max(candidates, key=lambda p: tuple(int(v) for v in re.findall(r"\d+", p.name)))


def guard_sockets(stack, port):
    """Reserve both transports before listening. Only the control port can change."""
    for attempt in range(16):
        with ExitStack() as pair:
            listener = pair.enter_context(socket.socket())
            listener.bind(('127.0.0.1', port))
            datagram = pair.enter_context(socket.socket(socket.AF_INET, socket.SOCK_DGRAM))
            try:
                datagram.bind(listener.getsockname())
            except OSError as error:
                collision = (error.errno in (errno.EADDRINUSE, errno.EACCES) or
                             getattr(error, 'winerror', None) in (10048, 10013))
                if port or attempt == 15 or not collision:
                    raise
                continue
            listener.listen()
            stack.enter_context(pair.pop_all())
            return listener, datagram


def guard_fixture(stack):
    """Only bind emulator host loopback. Require a reachable control on both transports."""
    nonce = secrets.token_hex(24)
    selector = stack.enter_context(selectors.DefaultSelector())
    counts = {f"{transport}_{kind}": 0 for transport in ("tcp", "udp") for kind in ("control", "853")}
    for port in (853, 0):
        kind = "853" if port else "control"
        listener, datagram = guard_sockets(stack, port)
        address = listener.getsockname()
        selector.register(listener, selectors.EVENT_READ, f"tcp_{kind}")
        selector.register(datagram, selectors.EVENT_READ, f"udp_{kind}")
    stop = threading.Event()
    marker = nonce.encode("ascii")

    def collect():
        while not stop.is_set():
            for key, _ in selector.select(0.1):
                if key.data.startswith("udp"):
                    data = key.fileobj.recvfrom(512)[0]
                else:
                    client, _ = key.fileobj.accept()
                    with client:
                        client.settimeout(1)
                        data = b""
                        try:
                            while len(data) < len(marker):
                                chunk = client.recv(len(marker) - len(data))
                                if not chunk:
                                    break
                                data += chunk
                        except OSError:
                            pass
                if data == marker:
                    counts[key.data] += 1

    thread = threading.Thread(target=collect, daemon=True)
    thread.start()
    stack.callback(thread.join)
    stack.callback(stop.set)
    return nonce, address[1], counts, thread


def require_wire_emulator(adb, operation="--dns-wire"):
    """Check the target before compiling or installing any device probe."""
    if (not re.fullmatch(r"emulator-\d+", adb[-1]) or
            run(adb + ["shell", "getprop", "ro.kernel.qemu"]).stdout.strip() != "1" or
            run(adb + ["shell", "getprop", "ro.build.type"]).stdout.strip() != "userdebug"):
        raise RuntimeError(f"{operation} requires an isolated userdebug Android emulator")


def discovery_counters(stack, adb):
    """Count only this probe's UDP markers. No rule changes a packet verdict."""
    require_wire_emulator(adb, '--lan-discovery')
    nonce = secrets.token_hex(16)
    chain = 'AP_LAN_' + secrets.token_hex(5)

    def firewall(*args):
        return run(adb + ['shell', 'su', '0', 'iptables', '-w', '3', *args], timeout=30).stdout

    firewall('-N', chain)
    stack.callback(firewall, '-X', chain)
    stack.callback(firewall, '-F', chain)
    firewall('-A', chain, '-o', 'tun+')
    for host, port in DISCOVERY_TARGETS.items():
        firewall('-A', chain, '!', '-o', 'tun+', '-p', 'udp', '-d', host, '--dport', str(port))
    jump = ['-p', 'udp', '-m', 'string', '--algo', 'kmp', '--string', nonce, '-j', chain]
    firewall('-I', 'OUTPUT', '1', *jump)
    stack.callback(firewall, '-D', 'OUTPUT', *jump)

    def read():
        listing = firewall('-nxvL', chain)
        counts = [int(line.split()[0]) for line in listing.splitlines() if re.match(r'^\s*\d+\s+\d+', line)]
        if len(counts) != len(DISCOVERY_TARGETS) + 1:
            raise RuntimeError('Incomplete discovery counters')
        return dict(zip(('tun', *DISCOVERY_TARGETS), counts, strict=True))

    return nonce, read


def dns_wire_counters(stack, adb):
    """Count all port 53 traffic and selected names without recording packets or changing verdicts."""
    # The device may have reconnected during the APK build.
    require_wire_emulator(adb)
    chain = "AP_COUNT_" + secrets.token_hex(5)
    queries = [b"".join(bytes([len(part)]) + part.encode("ascii") for part in name.split(".")) + b"\0"
               for name in WIRE_NAMES]

    def firewall(binary, args):
        return run(adb + ["shell", "su", "0", binary, "-w", "3", *args], timeout=30).stdout

    def read(binary):
        listing = firewall(binary, ["-nxvL", chain])
        counts = [int(line.split()[0]) for line in listing.splitlines() if re.match(r"^\s*\d+\s+\d+", line)]
        if len(counts) != len(WIRE_TOTALS) + len(queries):
            raise RuntimeError(f"Incomplete {binary} counters for {chain}")
        return dict(zip(WIRE_TOTALS + WIRE_NAMES, counts))

    def remove(binary):
        firewall(binary, ["-F", chain])
        firewall(binary, ["-X", chain])

    for binary, loopback in (("iptables", "127.0.0.1"), ("ip6tables", "::1")):
        firewall(binary, ["-N", chain])
        stack.callback(remove, binary)
        # The OUTPUT jump already restricts dport and interface. Count each
        # transport even when a query spans segments or uses an unrelated name.
        for protocol in ("tcp", "udp"):
            firewall(binary, ["-A", chain, "-p", protocol])
        for query in queries:
            firewall(binary, ["-A", chain, "-m", "string", "--algo", "kmp", "--icase",
                              "--hex-string", f"'|{query.hex()}|'"])
        for protocol in ("udp", "tcp"):
            match = ["!", "-o", "tun+", "-p", protocol, "--dport", "53", "-j", chain]
            firewall(binary, ["-I", "OUTPUT", "1", *match])
            stack.callback(firewall, binary, ["-D", "OUTPUT", *match])
        # The loopback SYN exercises TCP, then one UDP datagram covers all
        # names. Closed ports are expected. Only the counters prove delivery.
        subprocess.run(adb + ["shell", "-T", "toybox", "nc", "-n", "-w", "1", "-z", loopback, "53"],
                       input=b"", capture_output=True, timeout=8)
        subprocess.run(adb + ["shell", "-T", "timeout", "-s", "KILL", "1", "toybox", "nc",
                              "-n", "-u", "-W", "1", loopback, "53"],
                       input=bytes(12) + b"".join(queries), capture_output=True, timeout=8)
        controls = read(binary)
        if any(controls[key] < 1 for key in WIRE_TOTALS):
            raise RuntimeError(f"{binary} did not observe both TCP and UDP controls")
        if any(controls[name] != 1 for name in WIRE_NAMES):
            raise RuntimeError(f"{binary} did not observe every DNS control name exactly once")

    # Installing and checking the second family takes several seconds over ADB.
    # Start both observation windows only after both controls have passed.
    for binary in ("iptables", "ip6tables"):
        firewall(binary, ["-Z", chain])
    return lambda: {"ipv4": read("iptables"), "ipv6": read("ip6tables")}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--serial", help="ADB serial; required when more than one device is connected")
    parser.add_argument("--vpn-package", default="com.blueokanna.arcadiaplus",
                        help="Expected VPN owner, including any application ID suffix")
    parser.add_argument("--apk", type=Path,
                        help="Verify a standalone VPN APK before and after the probe and record its SHA-256")
    parser.add_argument("--expect-ipv4", type=ipaddress.IPv4Address, help="Expected public IPv4 exit")
    parser.add_argument("--expect-ipv6", type=ipaddress.IPv6Address, help="Expected public IPv6 exit")
    fixture = parser.add_mutually_exclusive_group()
    fixture.add_argument("--local-route", choices=("rule", "global", "global-via-rule"),
                         help="Check the selected route with the offline VPN fixture and skip public requests")
    fixture.add_argument("--dns-boundary", action="store_true",
                         help="Check IPv4 and IPv6 DNS interception and failure with the offline DNS profile")
    fixture.add_argument('--lan-discovery', action='store_true',
                         help='Check VPN routes and send local UDP markers on an isolated userdebug emulator')
    parser.add_argument('--discovery-interface',
                        help='With --lan-discovery, require an IPv4 default route and every send on this interface')
    parser.add_argument('--fake-ip', nargs='?', const='new', type=lambda value: value if value == 'new' else fixture_ip(value),
                        help='With --local-route rule, verify the Fake-IP fixture. Supply an earlier address to dial before DNS.')
    parser.add_argument("--dns-guard", action="store_true",
                        help="With --dns-boundary, test TCP and UDP 853 against emulator host loopback")
    parser.add_argument("--dns-wire", action="store_true",
                        help="With --dns-boundary, use su on an isolated userdebug emulator to count all TCP/UDP 53 packets and selected names outside tun+")
    parser.add_argument("--sdk", type=Path, help="Android SDK directory")
    parser.add_argument("--rounds", type=int, choices=range(1, 11), default=1)
    parser.add_argument("--delay", type=int, choices=range(601), default=0,
                        help="Seconds before requests, allowing a controlled lock-screen test")
    parser.add_argument("--output", type=Path, default=ROOT / ".build/android-validation/report.json")
    parser.add_argument("--keep-probe", action="store_true", help="Keep a newly installed diagnostic APK for another run")
    args = parser.parse_args()
    if args.fake_ip is not None and args.local_route != 'rule':
        parser.error('--fake-ip requires --local-route rule and the Fake-IP fixture')
    if args.discovery_interface is not None and (not args.lan_discovery or
                                                 not discovery_interface(args.discovery_interface)):
        parser.error('--discovery-interface requires --lan-discovery and a physical interface name')
    if (args.local_route or args.dns_boundary or args.lan_discovery) and (args.expect_ipv4 or args.expect_ipv6):
        parser.error("Public exit checks require an online test")
    sdk = args.sdk or Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or
                           (Path(os.environ.get("LOCALAPPDATA", "")) / "Android/Sdk"))
    adb_binary = sdk / "platform-tools" / ("adb.exe" if os.name == "nt" else "adb")
    if not adb_binary.is_file():
        raise RuntimeError("ADB not found; pass --sdk or set ANDROID_SDK_ROOT")
    devices = [line.split()[0] for line in run([adb_binary, "devices"]).stdout.splitlines()[1:]
               if len(line.split()) == 2 and line.split()[1] == "device"]
    serial = args.serial or (devices[0] if len(devices) == 1 else None)
    if serial is None or serial not in devices:
        raise RuntimeError("Select one connected, authorized device with --serial")
    if args.dns_guard and (not args.dns_boundary or not serial.startswith("emulator-")):
        parser.error("--dns-guard requires --dns-boundary and a local Android emulator")
    if args.dns_wire and (not args.dns_boundary or not args.serial):
        parser.error("--dns-wire requires --dns-boundary and an explicit emulator --serial")
    adb = [adb_binary, "-s", serial]
    if args.lan_discovery:
        if not args.serial:
            parser.error('--lan-discovery requires an explicit emulator --serial')
        require_wire_emulator(adb, '--lan-discovery')
    if args.dns_wire:
        require_wire_emulator(adb)
    network = vpn_network(run(adb + ["shell", "dumpsys", "connectivity"]).stdout, args.vpn_package)
    if network is None:
        raise RuntimeError("ArcadiaPlus VPN is not connected; start it on the phone first")
    digest = verify_apk(adb, args.vpn_package, args.apk) if args.apk else None

    build_tools = newest(sdk / "build-tools", "*")
    android_jar = newest(sdk / "platforms", "android-*") / "android.jar"
    java, javac, keytool = (shutil.which(name) for name in ("java", "javac", "keytool"))
    if not all((java, javac)):
        raise RuntimeError("A JDK with java and javac must be on PATH")
    build = ROOT / ".build/android-validation/probe"
    classes = build / "classes"
    classes.mkdir(parents=True, exist_ok=True)
    sources = ROOT / "scripts/android_probe"
    run([javac, "--release", "8", "-cp", android_jar, "-d", classes, *sorted(sources.glob("*.java"))])
    run([java, "-cp", build_tools / "lib/d8.jar", "com.android.tools.r8.D8", "--min-api", "24",
         "--lib", android_jar, "--output", build / "dex.jar", *sorted(classes.rglob("*.class"))])
    extension = ".exe" if os.name == "nt" else ""
    run([build_tools / ("aapt" + extension), "package", "-f", "-M", sources / "AndroidManifest.xml",
         "-I", android_jar, "-F", build / "base.apk"])
    with zipfile.ZipFile(build / "dex.jar") as dex, zipfile.ZipFile(build / "base.apk", "a") as apk:
        apk.writestr("classes.dex", dex.read("classes.dex"))
    run([build_tools / ("zipalign" + extension), "-f", "4", build / "base.apk", build / "aligned.apk"])
    # A disposable diagnostic identity, never the application's release key.
    keystore = Path.home() / ".android/debug.keystore"
    if not keystore.exists():
        keystore = build / "probe.keystore"
        if not keystore.exists():
            if not keytool:
                candidate = Path(javac).resolve().parent / ("keytool.exe" if os.name == "nt" else "keytool")
                keytool = str(candidate) if candidate.is_file() else None
            if not keytool:
                raise RuntimeError("keytool is needed to create a disposable diagnostic signing key")
            run([keytool, "-genkeypair", "-keystore", keystore, "-storepass", "android", "-keypass", "android",
                 "-alias", "androiddebugkey", "-keyalg", "RSA", "-keysize", "2048", "-validity", "30",
                 "-dname", "CN=ArcadiaPlus Diagnostic"])
    run([java, "-jar", build_tools / "lib/apksigner.jar", "sign", "--ks", keystore,
         "--ks-pass", "pass:android", "--key-pass", "pass:android", "--out", build / "probe.apk", build / "aligned.apk"])
    was_installed = "package:" in run(adb + ["shell", "pm", "path", PROBE], check=False).stdout
    installed_here = False
    try:
        install = run(adb + ["install", "-r", build / "probe.apk"])
        if "Success" not in install.stdout:
            raise RuntimeError("Diagnostic APK installation did not report success")
        installed_here = True
        timed_out = False
        wire = None
        extras = ["-e", "rounds", str(args.rounds), "-e", "delay", str(args.delay)]
        if args.local_route:
            extras += ["-e", "localRoute", args.local_route]
        if args.fake_ip is not None:
            extras += ['-e', 'fakeIp', args.fake_ip]
        if args.dns_boundary:
            extras += ["-e", "dnsBoundary", "true"]
        for option, address in [("ipv4", args.expect_ipv4), ("ipv6", args.expect_ipv6)]:
            if address is not None:
                extras += ["-e", option, str(address)]
        with ExitStack() as stack:
            guard_port = None
            if args.lan_discovery:
                def defaults():
                    routes = run(adb + ['shell', 'su', '0', 'ip', '-4', 'route', 'show', 'table', 'all'])
                    return default_ipv4_interfaces(routes.stdout)

                nonce, read_discovery = discovery_counters(stack, adb)
                extras += ['-e', 'lanDiscovery', nonce]
                interfaces = {'before': defaults()}
            if args.dns_wire:
                read_wire = dns_wire_counters(stack, adb)
            if args.dns_guard:
                nonce, guard_port, counts, collector = guard_fixture(stack)
                extras += ["-e", "guardNonce", nonce, "-e", "guardPort", str(guard_port)]
            # Only the instrumentation deadline can produce a partial report.
            # Counter setup, read and cleanup errors must abort the run.
            try:
                test_output = run(adb + ["shell", "am", "instrument", "-w", *extras, COMPONENT],
                                  timeout=args.delay + args.rounds * 180).stdout
            except subprocess.TimeoutExpired as error:
                timed_out = True
                captured = error.stdout or b""
                test_output = captured.decode("utf-8", errors="replace") if isinstance(captured, bytes) else captured
                test_output += "\nFAIL instrumentation exceeded the test deadline\n"
                run(adb + ["shell", "am", "force-stop", PROBE])
            if args.dns_guard and not collector.is_alive():
                raise RuntimeError("Guard listener stopped during the probe")
            if args.dns_wire:
                wire = read_wire()
            if args.lan_discovery:
                interfaces['after'] = defaults()
                discovery = read_discovery()
        still_owned = network == vpn_network(run(adb + ["shell", "dumpsys", "connectivity"]).stdout, args.vpn_package)
        passed = not timed_out and 'INSTRUMENTATION_RESULT: failures=0' in test_output.splitlines() and still_owned
        output = test_output.split('INSTRUMENTATION_RESULT:', 1)[0].strip()
        if args.dns_boundary:
            passed = passed and complete_dns_probe(output, network, args.rounds, guard_port)
        if args.lan_discovery:
            passed = passed and complete_discovery_probe(output, network, args.rounds, args.discovery_interface)
            passed = passed and discovery == {'tun': 0, **dict.fromkeys(DISCOVERY_TARGETS, args.rounds)}
            if args.discovery_interface:
                passed = passed and all(args.discovery_interface in names for names in interfaces.values())
        report = {
            "time_utc": datetime.now(timezone.utc).isoformat(),
            "model": run(adb + ["shell", "getprop", "ro.product.model"]).stdout.strip(),
            "sdk": run(adb + ["shell", "getprop", "ro.build.version.sdk"]).stdout.strip(),
            "rounds": args.rounds, "vpn_owner_confirmed": still_owned, "passed": passed,
            "timed_out": timed_out,
            "output": output,
        }
        if digest is not None:
            if installed_apk_sha256(adb, args.vpn_package) != digest:
                raise RuntimeError("The installed VPN APK changed during the probe")
            report["apk_sha256"] = digest
        if args.local_route:
            report["local_route"] = args.local_route
        if args.lan_discovery:
            report['lan_discovery'] = discovery
            report['ipv4_default_interfaces'] = interfaces
            report['expected_interface'] = args.discovery_interface
            print('IPv4 default interfaces', interfaces)
            print('Discovery UDP counters', discovery)
        if args.fake_ip is not None:
            address = fake_ip_evidence(output, network, args.rounds, args.fake_ip)
            passed = passed and address is not None
            report.update(passed=passed, fake_ip=address, previous_fake_ip=None if args.fake_ip == 'new' else args.fake_ip)
        if args.dns_boundary:
            report["dns_boundary"] = True
        if args.dns_wire:
            passed = passed and wire is not None and not any(any(family.values()) for family in wire.values())
            report.update(passed=passed, dns_wire_outside_tun=wire)
            print("TCP/UDP 53 counters outside tun+", wire)
        if args.dns_guard:
            passed = passed and all(counts[f"{kind}_control"] == args.rounds and
                                    counts[f"{kind}_853"] == 0 for kind in ("tcp", "udp"))
            report.update(passed=passed, guard_received=counts)
            print("Host marker counts", counts)
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(report["output"])
        print(f"Report: {args.output}")
        return 0 if passed else 1
    finally:
        if installed_here and not was_installed and not args.keep_probe:
            run(adb + ["uninstall", PROBE])


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.SubprocessError, OSError) as error:
        print(f"Device verification failed: {error}", file=sys.stderr)
        sys.exit(1)
