import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadiaplus/src/services/ip_probe_client.dart';
import 'package:arcadiaplus/src/services/network_speed_test.dart';
import 'package:arcadiaplus/src/services/speed_test_endpoint.dart';
import 'package:flutter_test/flutter_test.dart';

const _cert = 'test/fixtures/speed_test/cert.pem';
const _key = 'test/fixtures/speed_test/key.pem';

class _TrustedFixture extends HttpOverrides {
  final _trust = SecurityContext()..setTrustedCertificates(_cert);

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(_trust);
}

// Route every request, including public lookup URLs, to the local TLS server.
class _FixtureClient implements HttpClient {
  _FixtureClient(this.server, this.hosts);
  final HttpServer server;
  final List<String> hosts;
  final _client = HttpClient();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) {
    hosts.add(uri.host);
    return _client.openUrl(
      method,
      uri.replace(host: '127.0.0.1', port: server.port),
    );
  }

  @override
  void close({bool force = false}) => _client.close(force: force);
  @override
  set autoUncompress(bool value) => _client.autoUncompress = value;
  @override
  set connectionTimeout(Duration? value) => _client.connectionTimeout = value;
  @override
  set maxConnectionsPerHost(int? value) =>
      _client.maxConnectionsPerHost = value;
  @override
  set userAgent(String? value) => _client.userAgent = value;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<HttpServer> _listen(void Function(HttpRequest) serve) async {
  final context = SecurityContext()
    ..useCertificateChain(_cert)
    ..usePrivateKey(_key);
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    context,
  );
  server.listen(serve);
  addTearDown(() => server.close(force: true));
  return server;
}

SpeedTestEndpoint _node(HttpServer server, [String path = '/']) =>
    SpeedTestEndpoint.customServer('https://127.0.0.1:${server.port}$path')!;

NetworkSpeedTest _test([int? port]) => NetworkSpeedTest(
  createClient: () => createProbeHttpClient(port != null, port ?? 0),
  hasHeadroom: () => true,
);

Future<SpeedTestReading> _run(
  NetworkSpeedTest test,
  List<SpeedTestEndpoint> nodes,
) async {
  final samples = <SpeedTestReading>[];
  await HttpOverrides.runWithHttpOverrides(
    () => test.run(nodes, samples.add),
    _TrustedFixture(),
  );
  return samples.last;
}

Future<void> _tunnel(Socket client, int port, Set<int> peerPorts) async {
  final input = StreamIterator(client);
  Socket? peer;
  try {
    final headers = BytesBuilder();
    while (await input.moveNext()) {
      headers.add(input.current);
      final text = ascii.decode(headers.toBytes());
      if (text.endsWith('\r\n\r\n')) {
        final line = text.split('\r\n').first;
        expect(line, 'CONNECT 127.0.0.1:$port HTTP/1.1');
        break;
      }
      expect(headers.length, lessThan(4096));
    }
    peer = await Socket.connect(InternetAddress.loopbackIPv4, port);
    peerPorts.add(peer.port);
    client.write('HTTP/1.1 200 Connection established\r\n\r\n');
    await client.flush();
    final download = client.addStream(peer);
    try {
      while (await input.moveNext()) {
        peer.add(input.current);
        await peer.flush();
      }
    } finally {
      peer.destroy();
      await download;
    }
  } on SocketException {
    // Either side may close first after the final response.
  } finally {
    await input.cancel();
    peer?.destroy();
    client.destroy();
  }
}

void main() {
  test('validates and normalizes a custom LibreSpeed base URL', () {
    expect(SpeedTestEndpoint.customServer(' '), isNull);
    expect(
      SpeedTestEndpoint.customServer('https://localhost:8443/backend')?.url,
      'https://localhost:8443/backend/',
    );
    for (final value in [
      'http://example.test/',
      'https://alice:token@example.test/',
      'https://example.test/backend?q=1',
      'https://example.test/#fragment',
      'https://example.test:65536/',
      'https://example.test/backend%2fother/',
    ]) {
      expect(
        () => SpeedTestEndpoint.customServer(value),
        throwsFormatException,
      );
      expect(SpeedTestEndpoint.savedCustomServer(value), isNull);
    }
  });

  test(
    'short downloads outrank latency and share the budget with retries',
    () async {
      final transfers = <(String, int)>[];
      final calls = <String>[];
      final payload = Uint8List(32 << 10);
      var active = 0;
      var peak = 0;
      final server = await _listen((request) async {
        final response = request.response;
        final node = request.uri.pathSegments.first;
        switch (request.uri.pathSegments.last) {
          case 'empty.php':
            calls.add(node);
            active++;
            if (active > peak) peak = active;
            if (node == 'invalid') response.statusCode = 302;
            await Future<void>.delayed(
              Duration(
                milliseconds: switch (node) {
                  'fast' => 370,
                  'next' => 170,
                  _ => 5,
                },
              ),
            );
            active--;
          case 'garbage.php':
            final size = int.parse(request.uri.queryParameters['ckSize']!);
            transfers.add((node, size));
            if (node == 'fast' && size > 1) {
              response.statusCode = 503;
            } else {
              response.headers.contentType = ContentType.binary;
              response.contentLength = size << 20;
              response.add(payload);
              await response.flush();
              if (size == 1 && node != 'fast') {
                await Future<void>.delayed(
                  Duration(milliseconds: node == 'next' ? 150 : 450),
                );
              }
              await response.addStream(
                Stream<List<int>>.fromIterable(
                  Iterable.generate(
                    response.contentLength ~/ payload.length - 1,
                    (_) => payload,
                  ),
                ),
              );
            }
          case 'getIP.php':
            response.headers.contentType = ContentType.json;
            response.write(
              '{"processedString":"203.0.113.42","rawIspInfo":{"isp":"Fixture","country_name":"China"}}',
            );
        }
        await response.close();
      });
      final nodes = [
        for (final id in ['fast', 'next', 'slow', 'invalid'])
          SpeedTestEndpoint.libreSpeed(
            id,
            id,
            'https://127.0.0.1:${server.port}/$id/',
            '',
            supportsUpload: false,
          ),
      ];
      final result = await _run(_test(), nodes);
      expect(result.phase, SpeedTestPhase.complete);
      expect(result.server?.id, 'next');
      expect(calls, unorderedEquals(nodes.map((n) => n.id)));
      expect(peak, inInclusiveRange(2, 3));
      expect(transfers, [
        ('slow', 1),
        ('next', 1),
        ('fast', 1),
        ('fast', 9),
        ('next', 9),
      ]);
      expect(result.downloadMbps, greaterThan(0));
    },
  );

  test(
    'cancel closes all active probes and leaves queued servers untouched',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      var requests = 0;
      final server = await _listen((request) async {
        if (++requests == 3) started.complete();
        await release.future;
        await request.response.close();
      });
      addTearDown(release.complete);
      final test = _test();
      final run = _run(test, [
        for (var i = 0; i < 6; i++) _node(server, '/$i/'),
      ]);
      await started.future.timeout(const Duration(seconds: 5));
      test.cancel();
      expect(
        (await run.timeout(const Duration(seconds: 1))).phase,
        SpeedTestPhase.cancelled,
      );
      expect(requests, 3);
    },
  );

  test('streams bounded HTTPS transfers via direct and CONNECT paths', () async {
    final requests = <(String, String)>[];
    final uploads = <int>[];
    final downloads = <int>[];
    final peerPorts = <int>{};
    final requestPorts = <int>{};
    final payload = Uint8List(32 << 10);
    final server = await _listen((request) async {
      final path = request.uri.path;
      requests.add((request.method, path));
      requestPorts.add(request.connectionInfo!.remotePort);
      final response = request.response;
      if (path == '/garbage.php') {
        final bytes = int.parse(request.uri.queryParameters['ckSize']!) << 20;
        downloads.add(bytes);
        response.headers.contentType = ContentType.binary;
        response.contentLength = bytes;
        await response.addStream(
          Stream<List<int>>.fromIterable(
            Iterable.generate(bytes ~/ payload.length, (_) => payload),
          ),
        );
      } else if (request.method == 'POST') {
        final size = await request.fold<int>(
          0,
          (sum, chunk) => sum + chunk.length,
        );
        uploads.add(size);
        expect(size, request.contentLength);
      } else if (path == '/getIP.php') {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'processedString': '203.0.113.42 - Example Transit',
            'rawIspInfo': '{"as_name":"Example Transit","country_name":"China","country":"CN"}',
          }),
        );
      }
      await response.close();
    });
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(proxy.close);
    proxy.listen((client) => _tunnel(client, server.port, peerPorts));

    for (final port in <int?>[null, proxy.port]) {
      final result = await _run(_test(port), [_node(server)]);
      expect(
        result.phase,
        SpeedTestPhase.complete,
        reason:
            'Proxy port $port, TLS requests $requests, tunnel ports $peerPorts',
      );
      expect(result.latency, greaterThan(Duration.zero));
      expect(result.downloadMbps, greaterThan(0));
      expect(result.uploadMbps, greaterThan(0));
      expect(result.identity?.sameServer, isTrue);
      expect(result.identity?.report.ip, '203.0.113.42');
      expect(result.identity?.report.organization, 'Example Transit');
      expect(result.identity?.report.location, 'China');
      expect(result.identity?.report.countryCode, 'CN');
      expect(downloads.single, NetworkSpeedTest.downloadLimitBytes);
      expect(
        uploads.reduce((a, b) => a + b),
        lessThanOrEqualTo(NetworkSpeedTest.uploadLimitBytes),
      );
      expect(requests.first, ('GET', '/empty.php'));
      expect(requests.last, ('GET', '/getIP.php'));
      expect(peerPorts, port == null ? isEmpty : unorderedEquals(requestPorts));
      requests.clear();
      uploads.clear();
      downloads.clear();
      requestPorts.clear();
    }
  });

  test(
    'a mirror enriches only matching exits and keeps the lookup label',
    () async {
      var primary = <String, dynamic>{'ip': '203.0.113.7', 'city': 'Paris'};
      var secondaryIp = '203.0.113.7';
      final hosts = <String>[];
      final server = await _listen((request) async {
        final response = request.response;
        if (request.uri.path == '/mirror') {
          final end =
              request.headers.value(HttpHeaders.rangeHeader) == 'bytes=0-0'
              ? 0
              : 8191;
          response.statusCode = 206;
          response.headers.contentType = ContentType.binary;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-$end/8192',
          );
          response.add(Uint8List(end + 1));
        } else {
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode(
              request.uri.path == '/geoip'
                  ? primary
                  : {
                      'ip': secondaryIp,
                      'isp': {'isp': 'Transit'},
                      'location': {'city': 'Other city', 'country_code': 'FR'},
                    },
            ),
          );
        }
        await response.close();
      });
      Future<SpeedTestReading> run() {
        hosts.clear();
        return _run(
          NetworkSpeedTest(
            createClient: () => _FixtureClient(server, hosts),
            hasHeadroom: () => true,
          ),
          [
            const SpeedTestEndpoint.mirror(
              'mirror',
              'Mirror',
              'https://mirror.test/mirror',
              'FR',
            ),
          ],
        );
      }

      final enriched = await run();
      expect(enriched.identity?.sameServer, isFalse);
      expect(enriched.identity?.report.organization, 'Transit');
      expect(enriched.identity?.report.location, 'Paris');
      expect(enriched.identity?.report.source, 'api.ip.sb · api.ipquery.io');
      expect(hosts, [
        'mirror.test',
        'mirror.test',
        'api.ip.sb',
        'api.ipquery.io',
      ]);

      secondaryIp = '203.0.113.8';
      final separate = await run();
      expect(separate.identity?.report.ip, '203.0.113.7');
      expect(separate.identity?.report.organization, isNull);
      expect(separate.identity?.report.source, 'api.ip.sb');

      primary['organization'] = 'First ISP';
      expect((await run()).identity?.report.organization, 'First ISP');
      expect(hosts, isNot(contains('api.ipquery.io')));

      primary = {'ip': '2001:db8::7', 'city': 'Paris'};
      secondaryIp = '2001:0DB8:0000:0000:0000:0000:0000:0007';
      final ipv6 = await run();
      expect(ipv6.identity?.sameServer, isFalse);
      expect(ipv6.identity?.report.ip, '2001:db8::7');
      expect(ipv6.identity?.report.organization, 'Transit');
      expect(ipv6.identity?.report.location, 'Paris');
      expect(ipv6.identity?.report.source, 'api.ip.sb · api.ipquery.io');

      for (final other in ['2001:db8::8', '203.0.113.7']) {
        secondaryIp = other;
        final different = await run();
        expect(different.identity?.report.organization, isNull);
        expect(different.identity?.report.source, 'api.ip.sb');
      }

      primary = {};
      secondaryIp = 'invalid';
      final missing = await run();
      expect(missing.phase, SpeedTestPhase.complete);
      expect(missing.downloadMbps, greaterThan(0));
      expect(missing.identity, isNull);
    },
  );

  test(
    'reports unavailable on redirects, invalid ranges and rejected proxies',
    () async {
      var requests = 0;
      final server = await _listen((request) async {
        requests++;
        final response = request.response;
        if (request.uri.path == '/mirror') {
          response.statusCode = 206;
          response.headers.contentType = ContentType.binary;
          response.headers.set(HttpHeaders.contentRangeHeader, 'bytes 1-1/16');
          response.add([0]);
        } else {
          response.statusCode = 302;
          response.headers.set(HttpHeaders.locationHeader, '/other');
        }
        await response.close();
      });
      final mirror = SpeedTestEndpoint.mirror(
        'mirror',
        'Mirror',
        'https://127.0.0.1:${server.port}/mirror',
        'RU',
      );
      final result = await _run(_test(), [_node(server), mirror]);
      expect(result.phase, SpeedTestPhase.unavailable);
      expect(result.downloadMbps, isNull);
      expect(requests, 2);

      final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(proxy.close);
      proxy.listen((client) async {
        await client.first;
        client.write('HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n');
        await client.close();
      });
      expect(
        (await _run(_test(proxy.port), [_node(server)])).phase,
        SpeedTestPhase.unavailable,
      );
      expect(requests, 2);
    },
  );

  test(
    'stops an active transfer and declines a run under memory pressure',
    () async {
      final downloading = Completer<void>();
      final finished = Completer<void>();
      final server = await _listen((request) async {
        final response = request.response;
        if (request.uri.path == '/garbage.php') {
          response.headers.contentType = ContentType.binary;
          response.contentLength = NetworkSpeedTest.downloadLimitBytes;
          response.add(Uint8List(32 << 10));
          await response.flush();
          downloading.complete();
          await finished.future;
          return;
        }
        await response.close();
      });
      addTearDown(() => finished.complete());
      final test = _test();
      final result = _run(test, [_node(server)]);
      await downloading.future.timeout(const Duration(seconds: 5));
      test.cancel();
      expect(
        (await result.timeout(const Duration(seconds: 1))).phase,
        SpeedTestPhase.cancelled,
      );

      final limited = NetworkSpeedTest(
        createClient: () =>
            throw StateError('The memory gate must precede the socket'),
        hasHeadroom: () => false,
      );
      expect(
        (await _run(limited, [_node(server)])).phase,
        SpeedTestPhase.memoryLimit,
      );
    },
  );
}
