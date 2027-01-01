// Opt in with RULESET_NATIVE_LIBRARY and ARCADIA_SING_BOX. Both protocol
// listeners and their HTTP(S) targets are local. The fixture needs no DNS or VPN.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/proxies_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/proxy_engine_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/proxy_engine_fake.dart';

const _peer = String.fromEnvironment('ARCADIA_SING_BOX');
const _native = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
final _local = InternetAddress.loopbackIPv4;

Future<String> _generate(String kind, [String? argument]) async {
  final result = await Process.run(File(_peer).absolute.path, [
    'generate',
    kind,
    ?argument,
  ], stdoutEncoding: utf8);
  if (result.exitCode != 0) throw StateError('Cannot generate test identity');
  return (result.stdout as String).trim().replaceAll('\r\n', '\n');
}

Future<void> _startPeer(Map<String, Object> config) async {
  final process = await Process.start(File(_peer).absolute.path, [
    'run',
    '-c',
    'stdin',
  ]);
  addTearDown(() async {
    process.kill();
    await process.exitCode;
  });
  final ready = Completer<void>();
  for (final stream in [process.stdout, process.stderr]) {
    stream.transform(utf8.decoder).transform(const LineSplitter()).listen((s) {
      if (!ready.isCompleted && s.contains('sing-box started')) {
        ready.complete();
      }
    });
  }
  unawaited(
    process.exitCode.then((_) {
      if (!ready.isCompleted) {
        ready.completeError(StateError('Peer startup failed'));
      }
    }),
  );
  // Pass transient identities only over stdin. Never include them in errors.
  process.stdin.add(utf8.encode(jsonEncode(config)));
  await process.stdin.close();
  await ready.future.timeout(const Duration(seconds: 10));
}

class _LocalPeer {
  final nodes = <String, Map<String, Object>>{};
  final hits = <String>[];
  int tlsConnections = 0;
  int tlsRequests = 0;

  Future<void> start(List<String> vision, List<String> quic) async {
    final pem = await _generate('tls-keypair', 'cover.test');
    final split = pem.indexOf('-----BEGIN CERTIFICATE-----');
    if (split <= 0) throw StateError('Missing generated certificate');
    final key = pem.substring(0, split);
    final certificate = pem.substring(split);
    final tls = SecurityContext()
      ..useCertificateChainBytes(utf8.encode(certificate))
      ..usePrivateKeyBytes(utf8.encode(key))
      ..setAlpnProtocols(['h2', 'http/1.1'], true);
    final cover = await HttpServer.bindSecure(_local, 0, tls);
    addTearDown(() => cover.close(force: true));
    cover.listen((request) => request.response.close());
    // The target presents the same certificate accepted on the QUIC hop.
    // Its DNS name matches. Only the node has a verification exception.
    final targetTls = await ServerSocket.bind(_local, 0);
    addTearDown(targetTls.close);
    targetTls.listen((socket) async {
      tlsConnections++;
      SecureSocket? secure;
      try {
        secure = await SecureSocket.secureServer(socket, tls);
        await for (final data in secure) {
          if (data.isEmpty) continue;
          tlsRequests++;
          secure.write('HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n');
          await secure.flush();
          break;
        }
      } on TlsException {
        // Expected when the client rejects the untrusted issuer.
      } on SocketException {
        // A TLS alert can also close the socket during the handshake.
      } finally {
        (secure ?? socket).destroy();
      }
    });
    final pair = await _generate('reality-keypair');
    String keyFor(String label) => const LineSplitter()
        .convert(pair)
        .singleWhere((s) => s.startsWith('$label:'))
        .split(':')
        .last
        .trim();
    final prefix = (await _generate('uuid')).substring(0, 34);
    final secret = await _generate('uuid');
    // A fresh UUID prefix and a two-digit suffix identify each local user.
    final visionIds = {
      for (final (i, name) in vision.indexed)
        name: '$prefix${i.toString().padLeft(2, '0')}',
    };
    final routes = <Map<String, Object>>[
      {
        'inbound': ['quic'],
        'network': 'tcp',
        'domain': ['cover.test'],
        'port': 443,
        'action': 'route',
        'outbound': 'local',
        'override_address': _local.address,
        'override_port': targetTls.port,
      },
    ];
    // Require both the expected inbound and the authenticated user. A
    // repeated default route cannot satisfy the per-user counts.
    for (final name in [...vision, ...quic]) {
      final target = await HttpServer.bind(_local, 0);
      addTearDown(() => target.close(force: true));
      target.listen((request) async {
        hits.add('$name ${request.method} ${request.uri.path}');
        request.response.statusCode = HttpStatus.noContent;
        await request.response.close();
      });
      routes.add({
        'inbound': [visionIds.containsKey(name) ? 'vision' : 'quic'],
        'auth_user': [name],
        'network': 'tcp',
        'domain': ['probe.invalid'],
        'port': 80,
        'action': 'route',
        'outbound': 'local',
        'override_address': _local.address,
        'override_port': target.port,
      });
    }
    final tcp = await ServerSocket.bind(_local, 0);
    final udp = await RawDatagramSocket.bind(_local, 0);
    final visionPort = tcp.port;
    final quicPort = udp.port;
    udp.close();
    await tcp.close();
    await _startPeer({
      'inbounds': [
        {
          'tag': 'vision',
          'type': 'vless',
          'listen': _local.address,
          'listen_port': visionPort,
          'users': [
            for (final name in vision)
              {
                'name': name,
                'uuid': visionIds[name],
                'flow': 'xtls-rprx-vision',
              },
          ],
          'tls': {
            'enabled': true,
            'server_name': 'cover.test',
            'reality': {
              'enabled': true,
              'handshake': {
                'server': _local.address,
                'server_port': cover.port,
              },
              'private_key': keyFor('PrivateKey'),
              'short_id': ['0012'],
            },
          },
        },
        {
          'tag': 'quic',
          'type': 'hysteria2',
          'listen': _local.address,
          'listen_port': quicPort,
          'users': [
            for (final name in quic)
              {'name': name, 'password': '$secret-$name'},
          ],
          'tls': {
            'enabled': true,
            'server_name': 'cover.test',
            'key': key,
            'certificate': certificate,
          },
        },
      ],
      'outbounds': [
        {'type': 'direct', 'tag': 'local'},
      ],
      'route': {
        'rules': [
          ...routes,
          {'action': 'reject'},
        ],
      },
    });
    final publicKey = keyFor('PublicKey');
    for (final name in vision) {
      nodes[name] = {
        'name': name,
        'server': _local.address,
        'port': visionPort,
        'type': 'vless',
        'uuid': visionIds[name]!,
        'flow': 'xtls-rprx-vision',
        'tls': true,
        'servername': 'cover.test',
        'client-fingerprint': 'chrome',
        'reality-opts': {'public-key': publicKey, 'short-id': '0012'},
      };
    }
    for (final name in quic) {
      nodes[name] = {
        'name': name,
        'server': _local.address,
        'port': quicPort,
        'type': 'hysteria2',
        'password': '$secret-$name',
        'sni': 'cover.test',
      };
    }
  }
}

Future<void> _install(String source) async {
  final prepared = SubscriptionContent.prepare(source);
  // A matcher on the raw strings would print credentials on failure.
  expect(prepared == source, isTrue);
  final config = ConfigConverter.convertLatencyCandidate((
    prepared,
    GeneralSettings(),
    DnsSettings(),
    const [],
    false,
  ));
  await core.initializeCorduit(configJson: config!);
  addTearDown(core.stopCorduit);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final available = _native.isNotEmpty && _peer.isNotEmpty;
  final skip = available
      ? false
      : 'Requires the native bridge and a local sing-box executable';
  setUpAll(() async {
    if (!available) return;
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(_native).absolute.path),
    );
    addTearDown(RustLib.dispose);
  });
  test(
    'offline probes authenticate Vision and isolate Hysteria2 trust per node',
    () async {
      final peer = _LocalPeer();
      await peer.start(['vision'], ['strict']);
      await _install(
        '''
dns: {enable: false}
proxies:
  - ${jsonEncode(peer.nodes['vision'])}
  - &quic ${jsonEncode(peer.nodes['strict'])}
  - {<<: *quic, name: explicit, skip-cert-verify: true}
  - {<<: *quic, name: verified, skip-cert-verify: false}
proxy-groups:
  - {name: Pool, type: select, proxies: [vision, strict, explicit, verified]}
rules: ['MATCH,REJECT']
'''
            .replaceAll('\n', '\r\n'),
      );
      const engine = NativeProxyEngine();
      Future<int> probe(String name) =>
          engine.measure(name, 'http://probe.invalid/$name');
      final untrusted = throwsA(
        isA<LatencyProbeFailure>().having(
          (e) => e.code,
          'category',
          'certificate',
        ),
      );
      await expectLater(probe('strict'), untrusted);
      await Future.wait([probe('vision'), probe('explicit')]);
      await expectLater(
        engine.measure('explicit', 'https://cover.test/check'),
        untrusted,
      );
      expect(peer.tlsConnections, 1);
      expect(peer.tlsRequests, 0);
      await expectLater(probe('verified'), untrusted);
      expect(
        peer.hits,
        unorderedEquals(['vision GET /vision', 'strict GET /explicit']),
      );
      expect(await core.isProxyRunning(), isFalse);
    },
    skip: skip,
  );
  test('a mixed batch authenticates 81 users once each and keeps the selector', () async {
    SharedPreferences.setMockInitialValues({});
    final peer = _LocalPeer();
    final vision = List.generate(48, (i) => 'vision-$i');
    final quic = List.generate(33, (i) => 'quic-$i');
    final names = [...vision, ...quic];
    await peer.start(vision, quic);
    for (final name in quic) {
      peer.nodes[name]!['skip-cert-verify'] = true;
    }
    final source = [
      'dns: {enable: false}',
      'proxies:',
      for (final node in peer.nodes.values) '  - ${jsonEncode(node)}',
      'proxy-groups:',
      for (final (group, members) in [
        ('Batch', names),
        ('Vision', vision),
        ('QUIC', quic),
      ])
        '  - {name: $group, type: select, proxies: [${members.join(', ')}], url: http://probe.invalid/check, timeout: 10000}',
      'rules:',
      for (var i = 0; i < 513; i++)
        '  - DOMAIN,entry-$i.invalid,${names[i % names.length]}',
      '  - MATCH,Batch',
      '',
    ].join('\r\n');
    await _install(source);
    const engine = ReadyNativeEngine();
    final provider = ProxiesProvider(engine: engine)..loadFromYaml(source);
    addTearDown(provider.dispose);
    await provider.syncSelectionsToRust();
    expect(provider.selectedGroupName, 'Batch');
    expect(await engine.selected('Batch'), names.first);
    expect(peer.hits, isEmpty);
    await provider.testAllLatencies();
    expect(provider.error, isNull);
    expect(peer.hits, unorderedEquals(names.map((name) => '$name GET /check')));
    expect(provider.latencyResults, hasLength(names.length));
    for (final name in names) {
      final result = provider.getLatency(name);
      expect(result?.isSuccess, isTrue, reason: '$name ${result?.error}');
    }
    final fastest = names.reduce(
      (a, b) =>
          provider.getLatency(a)!.latencyMs! <=
              provider.getLatency(b)!.latencyMs!
          ? a
          : b,
    );
    expect(provider.lowestLatency?.proxyName, fastest);
    expect(await engine.selected('Batch'), names.first);
    expect(await core.isProxyRunning(), isFalse);
  }, skip: skip);
}
