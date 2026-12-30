// Opt in with --dart-define=ARCADIA_SPEED_LIBRARY=... and
// --dart-define=ARCADIA_SING_BOX=... . Each successful path uses 10 MiB.
// ARCADIA_SPEED_ALIDNS_IPV4=true selects the AliDNS DoH preset for both exits.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/frb_generated.dart';
import 'package:arcadiaplus/src/services/core_speed_test.dart';
import 'package:arcadiaplus/src/services/dashboard_diagnostics.dart';
import 'package:arcadiaplus/src/services/encrypted_dns_policy.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';

Future<int> _port(InternetAddress address) async {
  final socket = await ServerSocket.bind(address, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

// The dashboard deliberately hides transport errors. Capture the failing
// operation for this live test without logging server or client details.
final class _ObservedProbe implements CoreSpeedTest {
  final _probe = CorduitSpeedTest();
  bool _cancelled = false;

  @override
  void cancel() {
    _cancelled = true;
    _probe.cancel();
  }

  @override
  Future<SpeedTestReading> measure(String? tag) async {
    final clock = Stopwatch()..start();
    try {
      return await _probe.measure(tag);
    } catch (error) {
      if (!_cancelled) {
        final message = error.toString();
        final stage = const {
          'direct connect': 'connect',
          'speed test tunnel': 'tunnel',
          'speed test TLS': 'tls',
          'speed test /meta': 'metadata',
          'speed test /__down': 'download',
          'speed test /__up': 'upload',
          'timed out': 'timeout',
        }.entries.where((entry) => message.contains(entry.key)).firstOrNull;
        stdout.writeln(
          jsonEncode({
            'path': tag == null ? 'direct' : 'proxy',
            'failure': stage?.value ?? 'unknown',
            'elapsed_ms': clock.elapsedMilliseconds,
          }),
        );
      }
      rethrow;
    }
  }
}

void main() {
  const library = String.fromEnvironment('ARCADIA_SPEED_LIBRARY');
  const peer = String.fromEnvironment('ARCADIA_SING_BOX');
  const aliDns = bool.fromEnvironment('ARCADIA_SPEED_ALIDNS_IPV4');
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Home measures direct and IPv6 CONNECT through the real Rust bridge',
    () async {
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(File(library).absolute.path),
      );
      final dir = await Directory.systemTemp.createTemp('arcadia-speed-');
      addTearDown(() => dir.delete(recursive: true));
      final v6 = InternetAddress.loopbackIPv6;
      final port = await _port(v6);
      final config = File('${dir.path}/peer.json');
      if (aliDns) {
        stdout.writeln(
          'fixture_dns=${EncryptedDnsPolicy.aliDnsHttps} family=IPv4',
        );
      }
      await config.writeAsString(
        jsonEncode({
          'log': {'level': 'info'},
          if (aliDns)
            'dns': {
              'servers': [
                {
                  'type': 'https',
                  'tag': 'speed-dns',
                  'server': Uri.parse(EncryptedDnsPolicy.aliDnsHttps).host,
                },
              ],
              'strategy': 'ipv4_only',
            },
          'inbounds': [
            {
              'type': 'http',
              'tag': 'speed',
              'listen': '::1',
              'listen_port': port,
            },
          ],
          'outbounds': [
            {'type': 'direct', 'tag': 'exit'},
          ],
          'route': {
            if (aliDns) 'default_domain_resolver': 'speed-dns',
            'rules': [
              {
                'domain': ['speed.cloudflare.com'],
                'port': 443,
                'action': 'route',
                'outbound': 'exit',
              },
              {'action': 'reject'},
            ],
          },
        }),
      );
      final process = await Process.start(File(peer).absolute.path, [
        'run',
        '-c',
        config.path,
      ], workingDirectory: dir.path);
      final ready = Completer<void>();
      var tunnels = 0;
      void log(String line) {
        if (line.contains('sing-box started') && !ready.isCompleted) {
          ready.complete();
        }
        if (line.contains('inbound/http[speed]') &&
            line.contains('speed.cloudflare.com:443')) {
          tunnels++;
        }
      }

      for (final stream in [process.stdout, process.stderr]) {
        stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(log);
      }
      addTearDown(() async {
        process.kill();
        await process.exitCode;
      });
      await ready.future.timeout(const Duration(seconds: 10));
      final stall = await ServerSocket.bind(v6, 0);
      addTearDown(stall.close);
      final handshaking = Completer<void>();
      stall.listen((socket) {
        final request = <int>[];
        var accepted = false;
        socket.listen(
          (chunk) {
            if (accepted) {
              if (!handshaking.isCompleted) handshaking.complete();
              return;
            }
            request.addAll(chunk);
            if (latin1.decode(request).contains('\r\n\r\n')) {
              accepted = true;
              socket.write('HTTP/1.1 200 Connection established\r\n\r\n');
            }
          },
          onDone: socket.destroy,
          onError: (Object _) => socket.destroy(),
        );
      });
      await core.startProxyFromYaml(
        yamlConfig: jsonEncode({
          'socks-port': await _port(InternetAddress.loopbackIPv4),
          'log-level': 'warn',
          if (aliDns)
            'dns': {
              'enable': true,
              'ipv6': false,
              'nameserver': [EncryptedDnsPolicy.aliDnsHttps],
            },
          'rules': ['MATCH,REJECT'],
          'proxies': [
            {'name': 'edge', 'type': 'http', 'server': '[::1]', 'port': port},
            {
              'name': 'stall',
              'type': 'http',
              'server': '::1',
              'port': stall.port,
            },
          ],
        }),
      );
      addTearDown(core.stopProxy);
      final diagnostics = DashboardDiagnostics(coreFactory: _ObservedProbe.new)
        ..configure(
          null,
          visible: true,
          coreAvailable: true,
          proxyRunning: true,
        );
      addTearDown(diagnostics.dispose);
      expect(await core.speedProxyTags(), unorderedEquals(['edge', 'stall']));
      final interrupted = diagnostics.measureProxy((_) async => 'stall');
      await handshaking.future.timeout(const Duration(seconds: 5));
      final clock = Stopwatch()..start();
      diagnostics.cancel();
      await interrupted.timeout(const Duration(seconds: 3));
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      expect(
        diagnostics.reading(SpeedPath.proxy).phase,
        SpeedTestPhase.cancelled,
      );
      final incomplete = <SpeedPath>[];
      for (final path in [SpeedPath.direct, SpeedPath.proxy]) {
        final direct = path == SpeedPath.direct;
        if (direct) {
          await diagnostics.measureDirect();
        } else {
          await diagnostics.measureProxy((_) async => 'edge');
        }
        final reading = diagnostics.reading(path);
        // Collect both outcomes even if the first egress is unreachable.
        if (reading.phase != SpeedTestPhase.complete) {
          incomplete.add(path);
          if (direct) expect(tunnels, 0);
          continue;
        }
        expect(reading.tag, direct ? isNull : 'edge');
        expect(tunnels, direct ? 0 : 1);
        expect(reading.site?.split(' · ').length, 3);
        expect(reading.site, startsWith('Cloudflare · '));
        final report = reading.identity!.report;
        final ip = InternetAddress.tryParse(report.ip);
        expect(
          ip != null && !ip.isLoopback && !ip.isLinkLocal && !ip.isMulticast,
          isTrue,
        );
        expect(report.organization?.isNotEmpty, isTrue);
        expect(report.location?.isNotEmpty, isTrue);
        if (aliDns) expect(ip?.type, InternetAddressType.IPv4);
        expect(reading.downloadMbps, greaterThan(0));
        expect(reading.uploadMbps, greaterThan(0));
        // Never log the client IP, ISP or city, including on assertion failure.
        stdout.writeln(
          jsonEncode({
            'path': path.name,
            'site': reading.site,
            'connects': tunnels,
            'family': ip!.type.name,
            'isp_present': true,
            'city_present': true,
            'down_mbps': reading.downloadMbps,
            'up_mbps': reading.uploadMbps,
            'latency_us': reading.latency!.inMicroseconds,
          }),
        );
      }
      expect(incomplete, isEmpty, reason: 'Every speed path must complete');
    },
    skip: library.isEmpty || peer.isEmpty,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
