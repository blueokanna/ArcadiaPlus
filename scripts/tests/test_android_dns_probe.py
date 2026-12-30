import importlib.util
import errno
import hashlib
import http.client
import json
import re
import subprocess
import tempfile
import unittest
from contextlib import ExitStack
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock, patch


spec = importlib.util.spec_from_file_location(
    "verify_device", Path(__file__).resolve().parents[1] / "verify_android_device.py"
)
probe = importlib.util.module_from_spec(spec)
spec.loader.exec_module(probe)

fixture_spec = importlib.util.spec_from_file_location(
    'android_vpn_fixture', Path(__file__).resolve().parents[1] / 'android_vpn_fixture.py'
)
fixture = importlib.util.module_from_spec(fixture_spec)
fixture_spec.loader.exec_module(fixture)


class DnsProfileTest(unittest.TestCase):
    def test_default_dns_keeps_the_explicit_fixture_pool_and_routing(self):
        def download(options):
            ports = {}

            def reverse(command, **kwargs):
                if '--no-rebind' in command:
                    ports[command[-2]] = int(command[-1].split(':')[-1])
                else:
                    self.assertEqual(command[-2], '--remove')
                    del ports[command[-1]]

            with patch.object(fixture.subprocess, 'run', side_effect=reverse), \
                    fixture.serve('emulator-5554', lambda **event: None, **options):
                client = http.client.HTTPConnection('127.0.0.1', ports['tcp:39601'], timeout=5)
                try:
                    client.request('GET', '/sub')
                    response = client.getresponse()
                    self.assertEqual(response.status, 200)
                    body = response.read()
                finally:
                    client.close()
            self.assertFalse(ports)
            return body

        explicit = download({'fake_ip': True})
        default = download({'default_dns': True})
        self.assertIn(b'enhanced-mode: fake-ip', explicit)
        self.assertNotIn(b'enhanced-mode', default)
        self.assertIn(b'fake-ip-range: 198.18.0.1/16', default)
        self.assertIn(b'DOMAIN,handover.example.org,ViaRule', default)
        self.assertEqual(default, explicit.replace(b'enhanced-mode: fake-ip, ', b''))
        self.assertEqual(download({}), fixture.PROFILE)
        with patch.object(fixture.subprocess, 'run') as run:
            with self.assertRaises(ValueError):
                with fixture.serve('emulator-5554', self.fail, fake_ip=True, default_dns=True):
                    self.fail('Conflicting DNS modes started a server')
            run.assert_not_called()


class InstalledApkTest(unittest.TestCase):
    def test_installed_digest_must_match_the_local_apk(self):
        adb = ["adb", "-s", "emulator-5554"]
        package = "com.blueokanna.arcadiaplus"
        path = "/data/app/~~one==/com.blueokanna.arcadiaplus-Two=/base.apk"
        with tempfile.TemporaryDirectory() as folder:
            local = Path(folder) / "app.apk"
            local.write_bytes(b"test apk")
            expected = hashlib.sha256(local.read_bytes()).hexdigest()
            for digest in [expected, "a" * 64, "short"]:
                replies = [SimpleNamespace(stdout="package:" + path + "\n"),
                           SimpleNamespace(stdout=f"{digest}  {path}\n")]
                with self.subTest(digest=digest), patch.object(probe, "run", side_effect=replies) as run:
                    if digest == expected:
                        self.assertEqual(probe.verify_apk(adb, package, local), digest)
                    else:
                        with self.assertRaises(RuntimeError):
                            probe.verify_apk(adb, package, local)
                    run.assert_called_with(adb + ["shell", "sha256sum", path])

    def test_rejects_split_apks_and_unexpected_shell_arguments(self):
        with patch.object(probe, "run") as run:
            with self.assertRaises(ValueError):
                probe.installed_apk_sha256([], "com.example app")
            run.assert_not_called()
            for path in ["package:/data/app/one/base.apk\npackage:/data/app/one/split.apk",
                         "package:/data/app/one;cmd/base.apk"]:
                run.return_value.stdout = path
                with self.assertRaises(RuntimeError):
                    probe.installed_apk_sha256([], "com.example.app")
            self.assertEqual(run.call_count, 2)


class DnsEvidenceTest(unittest.TestCase):
    def recorded_sessions(self):
        folder = Path(__file__).resolve().parents[2] / 'docs/benchmarks'
        prefix = '2026-12-30-android-api35-'
        normal = {p.name.removeprefix(prefix + 'corduit-'): p
                  for p in folder.glob(prefix + 'corduit-0.5.2*.json')}
        strict = {p.name.removeprefix(prefix + 'strict-'): p
                  for p in folder.glob(prefix + 'strict-0.5.2*.json')}
        builds = {'0.5.2-hot15.json': 487424813, '0.5.2-hot19.json': 389547869}
        self.assertTrue({'0.5.2.json', *builds} <= normal.keys())
        self.assertEqual(normal.keys(), strict.keys())
        libraries = None
        packages = set()
        for name in sorted(normal):
            session = json.loads(normal[name].read_bytes())
            protected = json.loads(strict[name].read_bytes())
            self.assertEqual(session['apk_sha256'], protected['apk_sha256'], name)
            self.assertEqual(set(session['libraries']), {'arm64-v8a', 'armeabi-v7a', 'x86_64'})
            if name in builds:
                self.assertEqual(session['apk_bytes'], builds[name])
                self.assertRegex(session['apk_sha256'], r'^[0-9a-f]{64}$')
                self.assertNotIn(session['apk_sha256'], packages)
                packages.add(session['apk_sha256'])
                if libraries is None:
                    libraries = session['libraries']
                self.assertEqual(libraries, session['libraries'])
            yield name, session, protected

    def check_discovery(self, report, network, interface, require_routes=False):
        self.assertTrue(probe.complete_discovery_probe(report['output'], network, 2, interface))
        self.assertEqual(report['lan_discovery'], {'tun': 0, **dict.fromkeys(probe.DISCOVERY_TARGETS, 2)})
        if require_routes or 'ipv4_default_interfaces' in report or 'expected_interface' in report:
            self.assertEqual(report['expected_interface'], interface)
            routes = report['ipv4_default_interfaces']
            self.assertEqual(set(routes), {'before', 'after'})
            for names in routes.values():
                self.assertEqual(names, sorted(set(names)))
                self.assertTrue(all(probe.discovery_interface(name) for name in names))
                self.assertIn(interface, names)

    def test_recorded_strict_dns_keeps_discovery_on_the_same_vpn(self):
        for name, _, result in self.recorded_sessions():
            with self.subTest(report=name):
                self.check_strict_dns(result)

    def check_strict_dns(self, result):
        self.assertEqual(result['settings'], {'allowLan': 'false', 'interceptDns': 'true', 'protectDns': 'true'})
        network = re.search(r'preserved strict VPN network (\d+), stopped the VPN and removed counter chains '
                            r'and ADB reverse mappings\.', result['stop'])[1]
        for label in ('dns', 'wifiDiscovery', 'cellularDiscovery'):
            report = result[label]
            self.assertEqual(report['apk_sha256'], result['apk_sha256'])
            self.assertTrue(report['passed'] and report['vpn_owner_confirmed'] and not report['timed_out'])
            self.assertEqual(report['rounds'], 2)
        dns = result['dns']
        port = re.search(r'^GUARD UDP port=(?!853 )([0-9]+) sent$', dns['output'], re.M)[1]
        self.assertTrue(probe.complete_dns_probe(dns['output'], network, 2, port))
        self.assertEqual(dns['guard_received'], {'tcp_control': 2, 'udp_control': 2, 'tcp_853': 0, 'udp_853': 0})
        counters = dict.fromkeys(probe.WIRE_TOTALS + probe.WIRE_NAMES, 0)
        self.assertEqual(dns['dns_wire_outside_tun'], {'ipv4': counters, 'ipv6': counters})
        for phase, interface in [('wifi', 'wlan0'), ('cellular', 'eth0')]:
            routes = result['routes'][phase]
            self.assertEqual([s.split()[1] for s in routes if s.startswith('throw ')],
                             ['224.0.0.0/4', '255.255.255.255', 'ff00::/8'])
            self.assertEqual(sum(s.startswith('default dev tun0 table tun0 ') for s in routes), 2)
            self.check_discovery(result[phase + 'Discovery'], network, interface)

    def test_recorded_android_vpn_handover_and_discovery(self):
        for name, result, _ in self.recorded_sessions():
            with self.subTest(report=name):
                self.check_handover(result, require_routes=name != '0.5.2.json')

    def check_handover(self, result, require_routes=False):
        network = re.search(r'VPN network (\d+) and released the VPN on stop\.', result['stop'])[1]
        address = result['beforeDisablingWifi']['fake_ip']
        self.assertEqual(address, result['afterDisablingWifi']['previous_fake_ip'])
        self.assertEqual(address, result['afterDisablingWifi']['fake_ip'])
        for label in ('beforeDisablingWifi', 'wifiDiscovery', 'afterDisablingWifi', 'cellularDiscovery'):
            report = result[label]
            self.assertEqual(report['apk_sha256'], result['apk_sha256'])
            self.assertTrue(report['passed'] and report['vpn_owner_confirmed'] and not report['timed_out'])
            self.assertEqual(report['rounds'], 2)
            if label.endswith('Discovery'):
                interface = 'wlan0' if label == 'wifiDiscovery' else 'eth0'
                self.check_discovery(report, network, interface, require_routes)
            else:
                previous = report['previous_fake_ip'] or 'new'
                self.assertEqual(probe.fake_ip_evidence(report['output'], network, 2, previous), address)
        expected = ['handover.example.org:8443'] * 7 + ['192.0.2.7:8443', '[2001:db8::7]:8443'] * 4
        for kind in ('connect', 'echo'):
            rows = [e for e in result['fixture'] if e['event'] == kind]
            self.assertCountEqual([r['authority'] for r in rows], expected)
            self.assertTrue(all(r['peer'] == 'ViaRule' for r in rows))
            if kind == 'echo':
                self.assertTrue(all(r['host_header_matches'] for r in rows))

    def test_handover_proves_the_previous_lease_before_renewal(self):
        address = '198.18.0.30'
        vpn = 'VPN uid=10051 network=37 interface=tun0 OK'
        echo = f'TCP host={address} result=ViaRule OK'
        retained = [echo, f'RETAINED address={address} OK']
        renewal = ['DNS UDP server=198.18.0.2 host=handover.example.org rcode=0 OK',
                   'DNS TCP server=198.18.0.2 host=handover.example.org rcode=0 OK', echo,
                   f'FAKE-IP address={address} domain=handover.example.org OK',
                   'TCP host=192.0.2.7 result=ViaRule OK', 'TCP host=2001:db8::7 result=ViaRule OK',
                   'TCP host=198.51.100.77 result=RST OK', vpn]
        first = '\n'.join([vpn, 'ROUND 1', *renewal, 'RESULT failures=0'])
        next_round = '\n'.join([vpn, 'ROUND 1', *retained, *renewal, 'RESULT failures=0'])
        both = '\n'.join([vpn, 'ROUND 1', *renewal, 'ROUND 2', *retained, *renewal, 'RESULT failures=0'])
        self.assertEqual(probe.fake_ip_evidence(first, '37', 1, 'new'), address)
        self.assertEqual(probe.fake_ip_evidence(next_round, '37', 1, address), address)
        self.assertEqual(probe.fake_ip_evidence(both, '37', 2, 'new'), address)
        for bad in [first, next_round.replace(address, '198.18.0.31'), next_round.replace('37', '38', 1),
                    next_round.replace(echo + '\n', '', 1), next_round.replace('DNS TCP', 'DNS UDP'),
                    next_round.replace('ViaRule', 'ViaGlobal', 1), next_round[:-1],
                    '\n'.join([vpn, 'ROUND 1', *renewal, *retained, 'RESULT failures=0'])]:
            self.assertIsNone(probe.fake_ip_evidence(bad, '37', 1, address))
        for bad in ['198.18.0.2', '198.18.0.244', '192.0.2.7', '::1', '198.18.256.3']:
            self.assertIsNone(probe.fake_ip_evidence(first.replace(address, bad), '37', 1, 'new'))

    def test_network_requires_one_exact_owner(self):
        package = 'com.example.vpn'
        state = 'network{37} ni{VPN CONNECTED} VPN:com.example.vpn}'
        self.assertEqual(probe.vpn_network(state, package), '37')
        self.assertIsNone(probe.vpn_network(state + '\n' + state, package))
        self.assertIsNone(probe.vpn_network(state.replace('vpn}', 'vpn.beta}'), package))
        self.assertIsNone(probe.vpn_network(state.replace('CONNECTED', 'DISCONNECTED'), package))

    def test_discovery_requires_unicast_controls_and_physical_sends_on_one_vpn(self):
        vpn = 'VPN uid=10051 network=37 interface=tun0 OK'
        checks = ['ROUTE 192.0.2.7 captured OK', 'ROUTE 2001:db8::7 captured OK',
                  'ROUTE ff02::fb excluded OK']
        checks += [f'ROUTE {address} excluded sent=wlan0 OK' for address in
                   ('224.0.0.167', '224.0.0.251', '224.0.0.252', '239.255.255.250', '255.255.255.255')]
        result = '\n'.join([vpn, 'ROUND 1', *checks, vpn, 'ROUND 2', *checks, vpn, 'RESULT failures=0'])
        self.assertTrue(probe.complete_discovery_probe(result, '37', 2))
        self.assertTrue(probe.complete_discovery_probe(result, '37', 2, 'wlan0'))
        self.assertFalse(probe.complete_discovery_probe(result, '37', 2, 'eth0'))
        self.assertFalse(probe.complete_discovery_probe(result.replace('wlan0', 'eth0', 1), '37', 2, 'wlan0'))
        self.assertTrue(probe.complete_discovery_probe(result.replace('wlan0', 'rmnet_data0'), '37', 2))
        for value in ('lo', 'tun0', 'tun1', 'dummy0', '', 'wlan0 FAIL', 'x' * 16):
            self.assertFalse(probe.complete_discovery_probe(result.replace('wlan0', value, 1), '37', 2))
        for bad in ['', result.replace('network=37', 'network=38', 1), result.replace(checks[0], checks[1], 1),
                    result.replace(checks[2] + '\n', '', 1), result.replace(checks[3], checks[4], 1),
                    result.replace('ROUND 2', 'ROUND 1'), result.replace('failures=0', 'failures=1')]:
            self.assertFalse(probe.complete_discovery_probe(bad, '37', 2))

    def test_discovery_underlay_ignores_tunnel_dummy_and_inactive_routes(self):
        offline = '''default dev dummy0 table dummy0 proto static scope link
default dev tun0 table tun0 proto static scope link
default via 10.0.2.2 dev wlan0 table wlan0 linkdown
unreachable default dev eth0
throw 224.0.0.0/4 table tun0 proto static scope link
10.0.2.0/24 dev wlan0 proto kernel scope link
default dev'''
        self.assertEqual(probe.default_ipv4_interfaces(offline), [])
        wifi = 'default via 10.0.2.2 dev wlan0 table wlan0 proto static'
        cell = 'default via 10.0.2.2 dev eth0 table eth0 proto static mtu 1500'
        self.assertEqual(probe.default_ipv4_interfaces('\n'.join([offline, wifi, cell, wifi])), ['eth0', 'wlan0'])
        self.assertEqual(probe.default_ipv4_interfaces('default dev rmnet_data0'), ['rmnet_data0'])

    def test_responses_must_cover_both_families_per_round_without_reconnecting(self):
        vpn = 'VPN uid=10051 network=37 interface=tun0 OK'
        answers = [f'DNS {proto} server={ip} host={host} rcode={rcode} OK'
                   for ip in ('10.0.2.2', 'fd00::53') for proto in ('TCP', 'UDP')
                   for host, rcode in [('vpn-dns-check.test', 0), ('failed-vpn-check.test', 2)]]
        report = '\n'.join([vpn, 'ROUND 1', *answers, vpn, 'ROUND 2', *answers, vpn, 'RESULT failures=0'])
        self.assertTrue(probe.complete_dns_probe(report, '37', 2))
        markers = '\n'.join(f'GUARD {proto} port={port} sent' for proto in ('UDP', 'TCP') for port in (59001, 853))
        guarded = report.replace(answers[-1], answers[-1] + '\n' + markers)
        self.assertTrue(probe.complete_dns_probe(guarded, '37', 2, '59001'))
        closed = guarded.replace('TCP port=853 sent', 'TCP port=853 closed java.net.SocketException: Connection reset', 1)
        self.assertTrue(probe.complete_dns_probe(closed, '37', 2, 59001))
        for changed in (report, guarded.replace('port=853', 'port=59001', 1),
                        guarded.replace('UDP port=853 sent', 'UDP port=853 closed error', 1),
                        guarded.replace('TCP port=59001 sent', 'TCP port=59001 closed error', 1),
                        guarded.replace('TCP port=853 sent', 'TCP port=853 FAIL before write', 1),
                        guarded.replace('port=853 sent', 'port=853 failed', 1),
                        guarded.replace(markers, markers + '\n' + markers, 1)):
            self.assertFalse(probe.complete_dns_probe(changed, '37', 2, '59001'))
        for changed in (report.replace('network=37', 'network=38', 1), report.replace('ROUND 2', 'ROUND 1'),
                        report.replace(answers[0], answers[1], 1), report.replace('rcode=2', 'rcode=0', 1),
                        report.replace(vpn, '', 1), report.replace('fd00::53', '10.0.2.2', 1), report[:-1], ''):
            with self.subTest(output=changed):
                self.assertFalse(probe.complete_dns_probe(changed, '37', 2))

    def test_only_an_ephemeral_udp_conflict_retries_and_releases_both_sockets(self):
        for port, code in [(0, errno.EADDRINUSE), (0, errno.EACCES), (853, errno.EADDRINUSE), (0, errno.ENOBUFS)]:
            sockets = [MagicMock() for _ in range(4)]
            for sock in sockets:
                sock.__enter__.return_value = sock
            sockets[1].bind.side_effect = OSError(code, 'bind')
            with self.subTest(port=port, code=code), patch.object(probe.socket, 'socket', side_effect=sockets), ExitStack() as stack:
                if port or code == errno.ENOBUFS:
                    with self.assertRaises(OSError):
                        probe.guard_sockets(stack, port)
                    sockets[2].__enter__.assert_not_called()
                else:
                    self.assertEqual(probe.guard_sockets(stack, port), tuple(sockets[2:]))
                    sockets[3].bind.assert_called_once_with(sockets[2].getsockname.return_value)
                    sockets[2].listen.assert_called_once_with()
                    sockets[2].__exit__.assert_not_called()
                sockets[0].listen.assert_not_called()
                for sock in sockets[:2]:
                    sock.__exit__.assert_called_once()
            for sock in sockets:
                self.assertEqual(sock.__enter__.call_count, sock.__exit__.call_count)


class WireCountersTest(unittest.TestCase):
    def setUp(self):
        self.adb = ["adb", "-s", "emulator-5554"]
        self.commands = []
        self.cleared = set()
        self.fail_at = None
        self.control = 1
        self.transports = [1, 1]
        self.discovery = [0, 2, 2, 2, 2, 2]

        def fake_run(command, **kwargs):
            if "getprop" in command:
                return SimpleNamespace(stdout="1" if command[-1] == "ro.kernel.qemu" else "userdebug")
            binary = command[command.index("0") + 1]
            args = command[command.index("-w") + 2:]
            self.commands.append((binary, args))
            if self.fail_at == (binary, args[0]):
                raise RuntimeError("fixture command failed")
            if args[0] == "-Z":
                self.cleared.add(binary)
            if args[0] == "-nxvL":
                counts = self.transports + [self.control] * len(probe.WIRE_NAMES)
                if args[1].startswith('AP_LAN_'):
                    counts = self.discovery
                if binary in self.cleared:
                    counts = [0] * len(counts)
                    if binary == "ip6tables":
                        counts[0] = 3
                        counts[len(probe.WIRE_TOTALS)] = 2
                return SimpleNamespace(stdout="\n".join(f"  {n}  100  all" for n in counts))
            return SimpleNamespace(stdout="")

        runner = patch.object(probe, "run", side_effect=fake_run)
        sender = patch.object(probe.subprocess, "run")
        self.addCleanup(runner.stop)
        self.addCleanup(sender.stop)
        runner.start()
        self.sender = sender.start()

    def test_real_device_serial_is_rejected_before_any_shell_command(self):
        with ExitStack() as stack, self.assertRaises(RuntimeError):
            probe.dns_wire_counters(stack, ["adb", "-s", "physical-device"])
        with ExitStack() as stack, self.assertRaises(RuntimeError):
            probe.discovery_counters(stack, ["adb", "-s", "physical-device"])
        self.assertEqual(self.commands, [])
        self.sender.assert_not_called()

    def test_discovery_counts_random_markers_by_destination_and_cleans_up(self):
        with ExitStack() as stack:
            nonce, read = probe.discovery_counters(stack, self.adb)
            self.assertRegex(nonce, r'^[0-9a-f]{32}$')
            self.assertEqual(read(), {'tun': 0, **dict.fromkeys(probe.DISCOVERY_TARGETS, 2)})
            self.discovery[0] = 1
            self.assertEqual(read()['tun'], 1)
            self.discovery.pop()
            with self.assertRaisesRegex(RuntimeError, 'Incomplete'):
                read()
        args = [cmd for name, cmd in self.commands if name == 'iptables']
        self.assertTrue(all('-j' not in cmd for cmd in args if cmd[0] == '-A'))
        self.assertEqual([cmd[0] for cmd in args[-3:]], ['-D', '-F', '-X'])
        jump, = [cmd for cmd in args if cmd[0] == '-I']
        self.assertIn(nonce, jump)
        self.assertEqual(args[-3][2:], jump[3:])

    def test_discovery_setup_failure_removes_the_private_chain(self):
        self.fail_at = ('iptables', '-A')
        with self.assertRaisesRegex(RuntimeError, 'fixture command'), ExitStack() as stack:
            probe.discovery_counters(stack, self.adb)
        self.assertEqual([cmd[0] for _, cmd in self.commands], ['-N', '-A', '-F', '-X'])

    def test_emulator_serial_alone_does_not_allow_root_commands(self):
        for properties in [["0"], ["1", "user"]]:
            with self.subTest(properties=properties), patch.object(
                probe, "run", side_effect=[SimpleNamespace(stdout=value) for value in properties]
            ) as run, self.assertRaisesRegex(RuntimeError, "userdebug"):
                probe.require_wire_emulator(self.adb)
            self.assertTrue(all("getprop" in call.args[0] for call in run.call_args_list))
        self.sender.assert_not_called()

    def test_loopback_control_and_dual_stack_counts(self):
        with ExitStack() as stack:
            read = probe.dns_wire_counters(stack, self.adb)
            result = read()
            self.assertFalse(any(result["ipv4"].values()))
            self.assertEqual(result["ipv6"]["tcp_53_packets"], 3)
            self.assertEqual(result["ipv6"]["udp_53_packets"], 0)
            self.assertEqual(result["ipv6"][probe.WIRE_NAMES[0]], 2)
        measurements = [(name, cmd[0]) for name, cmd in self.commands if cmd[0] in ("-nxvL", "-Z")]
        self.assertEqual(measurements, [(name, command) for command in ("-nxvL", "-Z", "-nxvL")
                                        for name in ("iptables", "ip6tables")])
        self.assertEqual([call.args[0][-2] for call in self.sender.call_args_list],
                         ["127.0.0.1", "127.0.0.1", "::1", "::1"])
        for tcp, udp in zip(self.sender.call_args_list[::2], self.sender.call_args_list[1::2]):
            self.assertIn("-z", tcp.args[0])
            self.assertIn("-u", udp.args[0])
            self.assertIn(b"\x07checkip\x03com\x00", udp.kwargs["input"])
            self.assertIn(b"\x03api\x06github\x03com\x00", udp.kwargs["input"])
            self.assertIn(b"\x0erelease-assets\x11githubusercontent\x03com\x00", udp.kwargs["input"])
        for binary in ("iptables", "ip6tables"):
            args = [cmd for name, cmd in self.commands if name == binary]
            self.assertTrue(all("-j" not in cmd for cmd in args if cmd[0] == "-A"))
            self.assertEqual([cmd[0] for cmd in args[-4:]], ["-D", "-D", "-F", "-X"])
            self.assertEqual(args[0][1], args[-1][1])

    def test_missing_control_never_counts_as_success(self):
        self.control = 0
        with self.assertRaisesRegex(RuntimeError, "control name"), ExitStack() as stack:
            probe.dns_wire_counters(stack, self.adb)
        self.assertEqual(self.commands[-1][1][0], "-X")

    def test_both_transport_controls_are_mandatory(self):
        for totals in ([0, 1], [1, 0]):
            self.transports = totals
            with self.subTest(totals=totals), self.assertRaisesRegex(RuntimeError, "TCP and UDP"), ExitStack() as stack:
                probe.dns_wire_counters(stack, self.adb)
            self.assertEqual(self.commands[-1][1][0], "-X")

    def test_second_family_failure_rolls_back_both_chains(self):
        self.fail_at = ("ip6tables", "-A")
        with self.assertRaisesRegex(RuntimeError, "fixture command"), ExitStack() as stack:
            probe.dns_wire_counters(stack, self.adb)
        removed = [binary for binary, cmd in self.commands if cmd[0] == "-X"]
        self.assertEqual(removed, ["ip6tables", "iptables"])

    def test_timeout_during_second_control_preserves_error_and_removes_both_hooks(self):
        timeout = subprocess.TimeoutExpired(["adb", "shell", "toybox", "nc"], 8)
        self.sender.side_effect = [None, None, timeout]
        with self.assertRaises(subprocess.TimeoutExpired) as raised, ExitStack() as stack:
            probe.dns_wire_counters(stack, self.adb)
        self.assertIs(raised.exception, timeout)
        self.assertFalse(self.cleared)
        for binary in ("iptables", "ip6tables"):
            commands = [cmd for name, cmd in self.commands if name == binary]
            self.assertEqual([cmd[0] for cmd in commands[-4:]], ["-D", "-D", "-F", "-X"])
            self.assertEqual(commands[0][1], commands[-1][-1])


if __name__ == "__main__":
    unittest.main()
