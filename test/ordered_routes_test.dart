import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/domain_ruleset_encoder.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/rule_catalog.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:arcadiaplus/src/utils/release_version.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/route_probe.dart';

const profile = '''
mixed-port: 17890
proxies:
  - {name: entry, type: socks5, server: 127.0.0.1, port: 1080}
  - {name: exit, type: http, server: exit.invalid, port: 8080}
proxy-groups:
  - {name: ordered, type: relay, proxies: [entry, exit]}
rules:
  - {match: 'AND,((NETWORK,tcp),(DST-PORT,443))', action: route, outbound: ordered}
  - {match: 'IP-CIDR,192.0.2.0/24', action: direct, no-resolve: true}
  - MATCH,REJECT
''';

final connectIpChain = profile
    .replaceFirst('type: socks5', 'type: connect-ip, sni: localhost')
    .replaceFirst('exit.invalid', '10.42.0.1');

final shadowsocksChain = profile
    .replaceFirst(
      'type: socks5',
      'type: ss, password: one, cipher: aes-128-gcm',
    )
    .replaceFirst(
      'type: http',
      'type: shadowsocks, password: two, method: chacha20-ietf-poly1305',
    );

const clashReality = '''
proxies:
  - name: reality-node
    type: vless
    server: edge.example
    port: 443
    uuid: 186d9288-78d7-48a7-9415-49aca63c5cc6
    tls: true
    client-fingerprint: chrome
    reality-opts:
      public-key: '09c0c222c6bad1f39d638b25d3c81d69624241e5331101cf59c8baf5f24ee153'
      short-id: '0011'
rules: ['MATCH,reality-node']
''';

const extended = '''
mixed-port: 17890
proxies:
  - {name: datagrams, type: connect-udp, server: 127.0.0.1, port: 443, sni: localhost, udp: true}
  - {name: sn, type: snell, server: localhost, port: 8443, psk: key, version: 5}
  - {name: legacy, type: ssr, server: localhost, port: 8444, password: key, cipher: aes-256-cfb, protocol: origin, obfs: plain}
  - {name: hy, type: hy1, server: localhost, port: 8445, auth-str: key, alpn: [hysteria]}
rules:
  - {match: 'NETWORK,udp', action: route, outbound: datagrams}
  - MATCH,REJECT
''';

String wire(String yaml) =>
    ConfigConverter.convertClashYamlToJson(yaml, requireCompleteRules: true);

Future<void> checkMixedCiphers() async {
  const source = '''
proxies:
  - {name: unavailable, type: ss, cipher: 2022-blake3-aes-128-gcm, server: a.invalid, port: 443, password: hidden}
  - {name: retained, type: ss, cipher: aes-128-gcm, server: b.invalid, port: 443, password: valid}
proxy-groups:
  - {name: chosen, type: select, proxies: [unavailable, retained]}
rules: ['DOMAIN,blocked.invalid,REJECT', 'MATCH,chosen']
''';
  // New imports must never silently lose a node. Existing profiles still
  // need the converter's safe fallback for legacy invalid cipher keys.
  expect(() => SubscriptionContent.prepare(source), throwsFormatException);
  final config = wire(source);
  final document = jsonDecode(config) as Map;
  final nodes = document['outbounds'] as List;
  expect(nodes.where((node) => node['tag'] == 'unavailable'), isEmpty);
  expect(nodes.where((node) => node['tag'] == 'retained'), hasLength(1));
  final group = nodes.singleWhere((node) => node['tag'] == 'chosen');
  expect(jsonDecode(group['options'])['outbounds'], ['retained']);
  expect((document['rules'] as List).map((r) => r['outbound']), [
    'REJECT',
    'chosen',
  ]);
  expect(await core.testConfig(configJson: config), isTrue);
  for (final invalid in [
    source.replaceFirst('[unavailable, retained]', '[unavailable]'),
    source.replaceFirst('[unavailable, retained]', '[unavailable, DIRECT]'),
    source.replaceFirst('MATCH,chosen', 'MATCH,unavailable'),
    source.replaceFirst('type: select', 'type: relay'),
  ]) {
    expect(() => SubscriptionContent.prepare(invalid), throwsFormatException);
    expect(() => wire(invalid), throwsException);
  }
}

Future<void> checkShareLinks() async {
  const uuid = '186d9288-78d7-48a7-9415-49aca63c5cc6';
  final vmess = base64Encode(
    utf8.encode(
      jsonEncode({
        'add': 'vm.example',
        'port': '443',
        'id': uuid,
        'net': 'ws',
        'path': '/socket',
        'tls': 'tls',
        'ps': 'vm',
      }),
    ),
  );
  final links = {
    'ss': 'ss://YWVzLTI1Ni1nY206cGFzcw@ss.example:443#ss',
    'vm': 'vmess://$vmess',
    'vl':
        'vless://$uuid@vl.example:443?security=tls&type=grpc&serviceName=sync&alpn=h2#vl',
    'tr': 'trojan://secret@tr.example:443?type=ws&path=%2Fsocket&host=tr.example#tr',
    's5': 'socks5://user:p%40ss@[::1]:1080#s5',
    'hy': 'hy2://secret@hy.example:443?sni=hy.example#hy',
  };
  final list = links.values.join('\r\n');
  final encoded = base64Url.encode(utf8.encode(list)).replaceAll('=', '');
  for (final source in [...links.values, list, encoded]) {
    final expected = source == list || source == encoded
        ? links.keys.toList()
        : [links.keys.firstWhere((key) => links[key] == source)];
    final config = wire(SubscriptionContent.prepare(source));
    final document = jsonDecode(config) as Map;
    final nodes = document['outbounds'] as List;
    final group = nodes.singleWhere((node) => node['tag'] == 'Proxy');
    expect(jsonDecode(group['options'])['outbounds'], expected);
    for (final name in expected) {
      expect(nodes.where((node) => node['tag'] == name), hasLength(1));
    }
    expect(document['rules'].last['outbound'], 'Proxy');
    expect(
      await core.testConfig(configJson: config),
      isTrue,
      reason: expected.join(','),
    );
  }
}

// matches(..., destination_port, ...) returns destination_port == 443.
const port443 =
    '0061736d01000000011301600e7f7f7f7f7f7f7f7f7f7f7f7f7f7f017f'
    '03020100070b01076d61746368657300000a0a010800200141bb03460b';
// Return 1 immediately for TCP on port 80, otherwise return 0.
const tcp80 =
    '0061736d01000000011301600e7f7f7f7f7f7f7f7f7f7f7f7f7f7f017f'
    '03020100070b01076d61746368657300000a1901170020004106460440'
    '4101200141d000460d011a0b41000b';
// Index by destination port minus 80. Cases 0 and 2 exit the inner block,
// all other ports (including unsigned underflow) return 0 from the function.
const ports80And82 =
    '0061736d01000000011301600e7f7f7f7f7f7f7f7f7f7f7f7f7f7f017f'
    '03020100070b01076d61746368657300000a16011400027f4100200141'
    'd0006b0e03000100010b450b';
const scriptProfile =
    '''
mixed-port: 17890
rules:
  - {match: 'AND,((WASM,$port443),(NETWORK,tcp))', action: reject}
  - WASM,$port443,DIRECT
  - MATCH,REJECT
''';

const namedScriptProfile =
    '''
mixed-port: 17890
wasm-scripts: {web: '$port443'}
sub-rules:
  web-traffic:
    - 'DOMAIN,example.test,REJECT'
rules:
  - 'SUB-RULE,(SCRIPT,web),web-traffic'
  - 'MATCH,DIRECT'
''';

const wireGuardProfile = '''
mixed-port: 17890
proxies:
  - {name: wg, type: wireguard, server: 192.0.2.1, port: 51820, privateKey: AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=, peer-public-key: AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=, ip: 10.1.0.2/32, mtu: 1420, udp: true}
rules:
  - MATCH,wg
''';
final wireGuardChain = wireGuardProfile.replaceFirst(
  'rules:\n  - MATCH,wg',
  '''  - {name: exit, type: http, server: 10.1.0.1, port: 3128}
proxy-groups:
  - {name: ordered, type: relay, proxies: [wg, exit]}
rules:
  - MATCH,ordered''',
);
const tsubasaChain = '''
mixed-port: 17890
proxies:
  - {name: tunnel, type: tsubasa, server: 192.0.2.11, port: 15300, password: fixture, ip: 10.9.0.2, ipv6: 'fd09::2'}
  - {name: exit, type: http, server: 'fd09::1', port: 3128}
proxy-groups:
  - {name: ordered, type: relay, proxies: [tunnel, exit]}
rules: ['MATCH,ordered']
''';
final ikev2Chain = profile
    .replaceFirst(
      'type: socks5, server: 127.0.0.1, port: 1080',
      'type: ikev2, server: vpn.invalid, psk: fixture, local-address: 10.1.0.2',
    )
    .replaceFirst('exit.invalid', '10.1.0.1');
const quicProfile = '''
mixed-port: 17890
proxies:
  - {name: h, type: hy2, server: localhost, port: 8443, auth: secret, up: 1, alpn: [h3], udp: true}
  - {name: t, type: tuic, server: localhost, port: 8444, uuid: f8a3a191-6215-459d-9220-670f062f39a0, password: secret, congestion_control: new-reno, reduce-rtt: false}
rules:
  - MATCH,REJECT
''';

const newProtocolNodes = '''
  - {name: ike, type: ike, server: 192.0.2.10, port: 500, auth: psk, psk: shared-secret}
  - {name: secure, type: sstp, server: sstp.example.com, port: 443, username: reader, password: secret, auth: pap, sni: sstp.example.com}
  - {name: control, type: ts, auth-key: tskey-test, control-url: https://control.example.com, hostname: arcadia, advertiseExitNode: false}
  - {name: mesh, type: et, peer: tcp://mesh.example.com:11010, network-name: arcadia, network-secret: shared-secret, secure-mode: true, peer-id: 7}
  - {name: shadow, type: shadow-tls, server: shadow.example.com, port: 443, password: secret, sni: shadow.example.com, version: 3, alpn: [h2, http/1.1], udp: false}
''';

const corduit048Tunnels =
    '''
mixed-port: 17890
proxies:
$newProtocolNodes
rules:
  - MATCH,ike
''';

// Each local CONNECT server identifies the selected route in its response.
// No test destination is resolved through the host network.
Future<void> exerciseReload(String version, Map<String, String> paths) async {
  final hasNewProtocols = ConfigConverter.supportsCorduit048(version);
  final probe = await RouteProbe.bind();
  final port = probe.port;
  final via = probe.via;
  String document(
    String condition,
    String outbound, {
    String secret = '',
    Map<String, String>? providers,
  }) {
    final sources = providers ?? paths;
    return ConfigConverter.convertClashYamlToJson(
      '''
mixed-port: $port
bind-address: 127.0.0.1
external-controller: 127.0.0.1:0
secret: '$secret'
dns: {enable: false}
proxies:
  - {name: first, type: http, server: 127.0.0.1, port: ${probe.firstPort}}
  - {name: second, type: http, server: 127.0.0.1, port: ${probe.secondPort}}
  - {name: socks, type: socks5, server: socks.invalid, port: 1080, udp: true, tls: false}
${hasNewProtocols ? newProtocolNodes : ''}
rule-providers:
  names: {type: file, behavior: domain, format: srs, path: '${sources['names']!.replaceAll('\\', '/')}' }
rules:
  - {match: 'AND,((RULE-SET,names),($condition))', action: route, outbound: $outbound}
  - MATCH,${outbound == 'first' ? 'second' : 'first'}
''',
      ruleProviderPaths: sources,
      requireCompleteRules: true,
    );
  }

  await core.initializeCorduit(configJson: document('DST-PORT,443', 'first'));
  try {
    expect((await core.getCorduitStatus()).running, isFalse);
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
    if (hasNewProtocols) {
      final outbounds = {
        for (final proxy in await core.getProxies())
          proxy.tag: proxy.protocolType,
      };
      expect(outbounds, containsPair('ike', 'ikev2'));
      expect(outbounds, containsPair('secure', 'sstp'));
      expect(outbounds, containsPair('control', 'tailscale'));
      expect(outbounds, containsPair('mesh', 'easytier'));
      expect(outbounds, containsPair('shadow', 'shadowtls'));
    }
    await core.startCorduit();
    expect((await core.getExternalControllerStatus()).running, isFalse);
    expect(await via('example.org', 443), 'first');
    expect(await via('missing.invalid', 443), 'second');
    final authenticated = document(
      'DST-PORT,443',
      'first',
      secret: 'local-test-token',
    );
    expect(await core.testConfig(configJson: authenticated), isTrue);
    await core.reloadCorduit(configJson: authenticated);
    final controller = await core.getExternalControllerStatus();
    expect(controller.running, isTrue);
    expect(controller.secretRequired, isTrue);
    expect(controller.addr, startsWith('127.0.0.1:'));
    expect(await via('example.org', 443), 'first');
    await core.reloadCorduit(configJson: document('DST-PORT,443', 'second'));
    expect((await core.getExternalControllerStatus()).running, isFalse);
    expect(await via('example.org', 443), 'second');
    final script = document('WASM,$port443', 'first');
    if (hasNewProtocols) {
      await core.reloadCorduit(configJson: script);
      expect(await via('example.org', 443), 'first');
      expect(await via('example.org', 80), 'second');
      expect(await via('missing.invalid', 443), 'second');
      await expectLater(
        core.reloadCorduit(
          configJson: script.replaceFirst('200141bb03460b', '200141bb03100b'),
        ),
        throwsA(anything),
      );
      expect(await via('example.org', 443), 'first');
      final earlyReturn = document('WASM,$tcp80', 'first');
      await core.reloadCorduit(configJson: earlyReturn);
      expect(await via('example.org', 80), 'first');
      expect(await via('example.org', 443), 'second');
      expect(await via('missing.invalid', 80), 'second');
      await expectLater(
        core.reloadCorduit(
          configJson: earlyReturn.replaceFirst('460d011a', '460d021a'),
        ),
        throwsA(anything),
      );
      expect(await via('example.org', 80), 'first');
      final table = document('WASM,$ports80And82', 'first');
      await core.reloadCorduit(configJson: table);
      for (final port in [79, 80, 81, 82, 83, 443]) {
        expect(
          await via('example.org', port),
          port == 80 || port == 82 ? 'first' : 'second',
          reason: 'br_table at port $port',
        );
      }
      await expectLater(
        core.reloadCorduit(
          configJson: table.replaceFirst('0e0300010001', '0e0300010002'),
        ),
        throwsA(anything),
      );
      expect(await via('example.org', 82), 'first');
      expect(await via('example.org', 81), 'second');

      // Install the bundled database only after the existing router has
      // already processed non-Geo traffic. Both destinations stay on loopback
      // CONNECT peers and only their literal addresses enter the country test.
      await core.setGeoipDatabasePath(
        path: File('assets/Country.mmdb').absolute.path,
      );
      final geo = jsonDecode(document('NETWORK,tcp', 'first')) as Map;
      geo['rules'][0]['rules'][0] = {
        'type': 'geoip',
        'payload': 'CN',
        'outbound': 'first',
        'no_resolve': true,
      };
      await core.reloadCorduit(configJson: jsonEncode(geo));
      expect(await via('223.5.5.5', 443), 'first');
      expect(await via('1.1.1.1', 443), 'second');
      geo['rules'][0]['rules'][0]['payload'] = 'bad-code';
      await expectLater(
        core.reloadCorduit(configJson: jsonEncode(geo)),
        throwsA(anything),
      );
      expect(await via('223.5.5.5', 443), 'first');
      if (const bool.fromEnvironment('LARGE_RULESET_TEST')) {
        final large = await _millionDomains();
        await core.reloadCorduit(
          configJson: document('DST-PORT,443', 'first', providers: large),
        );
        for (final row in [0, 500000, 999999]) {
          expect(await via('host-$row.example', 443), 'first');
        }
        expect(await via('host-1000000.example', 443), 'second');
        expect(await via('sub.host-999999.example', 443), 'second');
        expect(await via('host-999999.example', 80), 'second');
      }
    } else {
      await expectLater(
        core.reloadCorduit(configJson: script),
        throwsA(anything),
      );
      expect(await via('example.org', 443), 'second');
    }
  } finally {
    await core.stopCorduit();
  }
}

Future<Map<String, String>> _millionDomains() async {
  final root = await Directory.systemTemp.createTemp('arcadia-scale-');
  addTearDown(() => root.delete(recursive: true));
  final file = File('${root.path}/domains.yaml');
  final sink = file.openWrite()..writeln('payload:');
  try {
    final chunk = StringBuffer();
    for (var i = 0; i < 1000000; i++) {
      chunk.writeln('- host-$i.example');
      if (chunk.length >= 65536) {
        sink.write(chunk.toString());
        chunk.clear();
        await sink.flush();
      }
    }
    sink.write(chunk.toString());
  } finally {
    await sink.close();
  }
  final service = RuleProviderService(storageRoot: () async => root);
  addTearDown(service.dispose);
  final profile = jsonEncode({
    'rule-providers': {
      'names': {'behavior': 'domain', 'type': 'file', 'path': file.path},
    },
    'rules': ['RULE-SET,names,REJECT', 'MATCH,DIRECT'],
  });
  final timer = Stopwatch()..start();
  final report = await service.prepare('scale', profile, allowLocalFiles: true);
  timer.stop();
  expect(report.entryCount, 1000000);
  final path = report.paths['names']!;
  expect(
    await core.validateBinaryRulesFile(
      path: path,
      behavior: 'domain',
      srs: true,
    ),
    1000000,
  );
  stdout.writeln(
    jsonEncode({
      'entries': report.entryCount,
      'prepareMs': timer.elapsedMilliseconds,
      'sourceBytes': await file.length(),
      'srsBytes': await File(path).length(),
    }),
  );
  return report.paths;
}

void main() {
  const library = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  test(
    'Shadowsocks hops keep both credentials and reject separate transports',
    () {
      final nodes = jsonDecode(wire(shadowsocksChain))['outbounds'] as List;
      expect(jsonDecode(nodes[2]['options'])['password'], 'one');
      expect(
        jsonDecode(nodes[3]['options'])['method'],
        'chacha20-ietf-poly1305',
      );
      expect(jsonDecode(nodes[4]['options'])['outbounds'], ['entry', 'exit']);
      for (final bad in [
        'plugin: obfs, plugin-opts: {mode: http}',
        'plugin-opts: {}',
        'method: aes-256-gcm',
        'tls: true',
        'udp: 1',
      ]) {
        final yaml = shadowsocksChain.replaceFirst(
          'type: ss,',
          'type: ss, $bad,',
        );
        expect(
          () => ConfigConverter.validateSubscription(yaml),
          throwsFormatException,
        );
        expect(() => wire(yaml), throwsException);
      }
      final missing = shadowsocksChain.replaceFirst('password: two, ', '');
      expect(
        () => ConfigConverter.validateSubscription(missing),
        throwsFormatException,
      );
      expect(
        () => wire(missing),
        throwsA(
          predicate((e) => e.toString().contains('Unsupported relay hop 2')),
        ),
      );
    },
  );
  test(
    'CONNECT-IP keeps the tunnel type and requires a verified stream transport',
    () {
      final profile = extended.replaceFirst('connect-udp', 'connect-ip');
      expect(
        ConfigConverter.parseProxyConfig(profile).proxies.first.displayType,
        'MASQUE · IP',
      );
      for (final alpn in ['h2', 'http/1.1']) {
        final node = jsonDecode(
          wire(profile.replaceFirst('udp: true', 'alpn: [$alpn]')),
        )['outbounds'][2];
        expect(node['outbound_type'], 'connect-ip');
        expect(jsonDecode(node['options'])['alpn'], [alpn]);
      }
      for (final option in [
        'alpn: [h3]',
        'alpn: [h2, http/1.1]',
        'udp: false',
        'username: only',
        'skip-cert-verify: true',
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(
            profile.replaceFirst('udp: true', option),
          ),
          throwsFormatException,
          reason: option,
        );
      }
    },
  );
  test('CONNECT-IP relay requires a numeric unicast second hop', () {
    for (final address in ['10.42.0.1', '"2001:db8::1"']) {
      ConfigConverter.validateSubscription(
        connectIpChain.replaceFirst('10.42.0.1', address),
      );
    }
    for (final invalid in [
      connectIpChain.replaceFirst('[entry, exit]', '[exit, entry]'),
      for (final address in [
        'exit.invalid',
        '127.0.0.1',
        '0.1.2.3',
        '169.254.1.1',
        '224.0.0.1',
        '255.255.255.255',
        '"::"',
        '"::1"',
        '"fe80::1"',
        '"ff02::1"',
        '"::ffff:10.42.0.1"',
      ])
        connectIpChain.replaceFirst('10.42.0.1', address),
    ]) {
      expect(
        () => ConfigConverter.validateSubscription(invalid),
        throwsFormatException,
        reason: invalid,
      );
    }
  });
  test(
    'Tsubasa starts a relay only with a distinct peer in a configured family',
    () {
      ConfigConverter.validateSubscription(tsubasaChain);
      ConfigConverter.validateSubscription(
        tsubasaChain.replaceFirst('fd09::1', '10.9.0.1'),
      );
      for (final source in [
        tsubasaChain.replaceFirst(", ipv6: 'fd09::2'", ''),
        tsubasaChain.replaceFirst('[tunnel, exit]', '[exit, tunnel]'),
        for (final host in [
          'fd09::2',
          '10.9.0.2',
          '::1',
          'ff02::1',
          'exit.invalid',
        ])
          tsubasaChain.replaceFirst('fd09::1', host),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(source),
          throwsFormatException,
        );
      }
    },
  );

  test('WireGuard relay needs a reachable numeric second hop', () {
    ConfigConverter.validateSubscription(wireGuardChain);
    ConfigConverter.validateSubscription(
      wireGuardChain
          .replaceFirst('ip: 10.1.0.2/32', 'ipv6: "2001:db8::2/128"')
          .replaceFirst('10.1.0.1', '"2001:db8::1"'),
    );
    for (final invalid in [
      wireGuardChain.replaceFirst('[wg, exit]', '[exit, wg]'),
      for (final server in [
        'exit.invalid',
        '"2001:db8::1"',
        '127.0.0.1',
        '0.0.0.0',
        '10.1.0.2',
        '224.0.0.1',
      ])
        wireGuardChain.replaceFirst('10.1.0.1', server),
    ]) {
      expect(
        () => ConfigConverter.validateSubscription(invalid),
        throwsFormatException,
      );
    }
  });

  test(
    'IKEv2 relay requires a configured inner address for the second hop',
    () {
      expect(wire(ikev2Chain), contains('relay-chain'));
      for (final yaml in [
        ikev2Chain.replaceFirst(', local-address: 10.1.0.2', ''),
        ikev2Chain.replaceFirst('10.1.0.1', 'exit.invalid'),
        ikev2Chain.replaceFirst('10.1.0.1', '10.1.0.2'),
        ikev2Chain.replaceFirst('10.1.0.1', "'2001:db8::1'"),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(yaml),
          throwsFormatException,
        );
      }
    },
  );
  test('WireGuard aliases, key lengths and inner addresses are checked', () {
    final config = jsonDecode(wire(wireGuardProfile));
    final options = jsonDecode(config['outbounds'][2]['options']);
    expect(
      options.keys,
      unorderedEquals(['local-address', 'private-key', 'public-key', 'mtu']),
    );
    expect(options['local-address'], '10.1.0.2/32');
    for (final (from, to) in [
      ('privateKey:', 'privateKey: bad, private-key:'),
      ('AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=', 'AAAA'),
      ('ip: 10.1.0.2/32', 'ip: 10.1.0.2/33'),
      ('ip: 10.1.0.2/32', 'ip: 127.0.0.1'),
      ('ip: 10.1.0.2/32', 'ipv6: 10.1.0.2'),
      ('ip: 10.1.0.2/32, mtu: 1420', 'ipv6: "2001:db8::2/128", mtu: 1279'),
      ('udp: true', 'udp: false'),
      ('udp: true', 'reserved: [1, 2]'),
    ]) {
      expect(
        () => ConfigConverter.validateSubscription(
          wireGuardProfile.replaceFirst(from, to),
        ),
        throwsFormatException,
        reason: to,
      );
    }
  });
  test(
    'routing budgets include nested modules and preserve regex punctuation',
    () {
      final large = '${port443}00812000${'00' * 4096}';
      final rules =
          jsonDecode(
                wire('''
mixed-port: 17890
rules:
  - 'PROCESS-NAME-REGEX,app[0-9]{1,3},REJECT'
  - 'AND,((PROCESS-PATH-REGEX,/bin/[a,b]{2,4}),(WASM,$large)),DIRECT'
  - MATCH,REJECT
'''),
              )['rules']
              as List;
      expect(rules[0]['rule_type'], 'process_name_regex');
      expect(rules[0]['payload'], 'app[0-9]{1,3}');
      expect(rules[1]['rules'][0]['type'], 'process_path_regex');
      expect(rules[1]['rules'][1]['payload'], large);
      final extra = '  - WASM,$port443,DIRECT\n' * 63;
      expect(
        () => ConfigConverter.validateSubscription(
          scriptProfile.replaceFirst('  - MATCH', '$extra  - MATCH'),
        ),
        throwsFormatException,
      );
    },
  );
  test('WASM predicates preserve exact bytes and action precedence', () {
    final rules = jsonDecode(wire(scriptProfile))['rules'] as List;
    expect(rules.first['rules'][0]['type'], 'wasm');
    expect(rules.first['rules'][0]['payload'], port443);
    expect(rules.first['outbound'], 'REJECT');
    expect(rules[1]['rule_type'], 'wasm');
    expect(rules[1]['payload'], port443);
    for (final bad in ['', 'abc', '${port443}z0', '${port443}0', '00' * 4097]) {
      expect(
        () => ConfigConverter.validateSubscription(
          scriptProfile.replaceFirst(port443, bad),
        ),
        throwsFormatException,
      );
    }
  });
  test(
    'named predicates and sub-rules share validation and provider discovery',
    () {
      final document = namedScriptProfile.replaceFirst(
        'DOMAIN,example.test,REJECT',
        'GEOSITE,example,REJECT',
      );
      final report = SubscriptionContent.prepareForImport(document);
      expect(jsonDecode(report.routeCheck!)['wasm_scripts'], {'web': port443});
      final paths = {'example': 'provider.txt'};
      final converted = jsonDecode(
        ConfigConverter.convertClashYamlToJson(
          document,
          ruleProviderPaths: paths,
          requireCompleteRules: true,
        ),
      );
      expect(
        converted['sub_rules']['web-traffic'].single['rule_type'],
        'rule_set',
      );
      for (final invalid in [
        namedScriptProfile.replaceFirst('SCRIPT,web', 'SCRIPT,missing'),
        namedScriptProfile.replaceFirst('),web-traffic', '),missing'),
        namedScriptProfile.replaceFirst(
          'DOMAIN,example.test,REJECT',
          'SUB-RULE,(NETWORK,tcp),web-traffic',
        ),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(invalid),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'QUIC option aliases are unambiguous and enforce protocol capabilities',
    () {
      final rows = jsonDecode(wire(quicProfile))['outbounds'] as List;
      expect(jsonDecode(rows[2]['options'])['password'], 'secret');
      expect(
        jsonDecode(rows[3]['options'])['congestion-controller'],
        'new-reno',
      );
      final tcpOnly =
          jsonDecode(
                wire(quicProfile.replaceFirst('udp: true', 'udp: false')),
              )['outbounds']
              as List;
      expect(jsonDecode(tcpOnly[2]['options'])['udp'], isFalse);
      for (final (from, to) in [
        ('auth: secret', 'auth: secret, password: other'),
        ('up: 1', 'up: 4294967296'),
        ('up: 1', 'up: -1'),
        ('up: 1', 'ports: 443-449'),
        ('up: 1', 'obfs: salamander, obfs-password: abc'),
        ('alpn: [h3]', 'alpn: [h2]'),
        ('new-reno', 'newreno, congestion-controller: newreno'),
        ('new-reno', 'bbr'),
        ('new-reno', 'cubic'),
        ('reduce-rtt: false', 'reduce-rtt: true'),
        ('reduce-rtt: false', 'zero-rtt-handshake: false, reduce-rtt: false'),
        ('reduce-rtt: false', 'skip-cert-verify: "false"'),
        ('reduce-rtt: false', 'heartbeat-interval: 99'),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(
            quicProfile.replaceFirst(from, to),
          ),
          throwsFormatException,
          reason: to,
        );
      }
    },
  );
  test(
    'UDP and TCP capabilities survive node parsing and strict conversion',
    () {
      final nodes = ConfigConverter.parseProxyConfig(extended);
      expect(nodes.proxies.map((e) => e.supportsHttpProbe), [
        false,
        true,
        true,
        true,
      ]);
      final rows = jsonDecode(wire(extended))['outbounds'] as List;
      expect(rows.map((e) => e['outbound_type']), [
        'direct',
        'reject',
        'masque',
        'snell',
        'shadowsocksr',
        'hysteria',
        'selector',
      ]);
      expect(jsonDecode(rows[2]['options']), {'sni': 'localhost'});
      expect(jsonDecode(rows[5]['options'])['alpn'], 'hysteria');
      for (final protocol in ['h3', 'h2', 'http/1.1']) {
        final yaml = extended.replaceFirst('udp: true', 'alpn: [$protocol]');
        final proxy = jsonDecode(wire(yaml))['outbounds'][2];
        expect(jsonDecode(proxy['options'])['alpn'], [protocol]);
      }
      for (final (from, to) in [
        ('udp: true', 'alpn: h3'),
        ('udp: true', 'alpn: []'),
        ('udp: true', 'alpn: [h3, h2]'),
        ('udp: true', 'alpn: [h3-29]'),
        ('sni: localhost', 'sni: 127.0.0.1'),
        ('udp: true', 'udp: false'),
        ('udp: true', 'username: reader'),
        ('udp: true', 'skip-cert-verify: true'),
        ('version: 5', 'version: 7'),
        ('version: 5', 'version: 6, mode: unknown'),
        ('protocol: origin', 'protocol: unsupported'),
        ('alpn: [hysteria]', 'alpn: [h3, hysteria]'),
        ('alpn: [hysteria]', 'udp: "true"'),
        ('alpn: [hysteria]', 'up: 0'),
      ]) {
        expect(
          () => wire(extended.replaceFirst(from, to)),
          throwsException,
          reason: to,
        );
      }
    },
  );
  test(
    'relay order, nested actions and local precedence survive conversion',
    () {
      final yaml = ProfileRuleOverrides.compose((
        profile,
        '''
rules:
  - {match: 'DOMAIN,first.invalid', action: reject}
''',
      ));
      ConfigConverter.validateSubscription(yaml);
      final config = jsonDecode(wire(yaml)) as Map;
      final chain = (config['outbounds'] as List).singleWhere(
        (row) => row['tag'] == 'ordered',
      );
      expect(chain['outbound_type'], 'relay-chain');
      expect(jsonDecode(chain['options'])['outbounds'], ['entry', 'exit']);
      final rules = config['rules'] as List;
      expect(rules.map((r) => r['outbound']), [
        'REJECT',
        'ordered',
        'DIRECT',
        'REJECT',
      ]);
      expect((rules[1]['rules'] as List).map((r) => r['outbound']), [
        'ordered',
        'ordered',
      ]);
      expect(rules[2]['no_resolve'], true);
      final preview = ConfigConverter.parseClashConfig(yaml);
      expect(preview.proxyGroups.first.isRelay, true);
      expect(preview.rules.first, 'DOMAIN,first.invalid,REJECT');
      expect(
        RuleCatalog.references({
          'rules': [
            {'match': 'NOT,((RULE-SET,external))', 'action': 'reject'},
          ],
        }).single.name,
        'external',
      );
    },
  );
  test('no fallback for missing hops, unsupported TLS, unknown actions or injected targets', () {
    for (final (from, to) in [
      ('entry, exit', 'entry, missing'),
      ('entry, exit', 'entry, entry'),
      ('entry, exit', 'entry, ordered'),
      ('entry, exit', 'entry'),
      ('type: relay', 'type: relay-chain'),
      ('type: relay', 'type: relay, use: []'),
      ('type: http', 'type: http, tls: true'),
      ('type: http', 'type: naive'),
      ('type: socks5', 'type: socks5, tls: true'),
      ('type: socks5', 'type: socks4, version: 4'),
      ('type: socks5', 'type: naive, skip-cert-verify: true'),
      ('type: socks5', 'type: naive, alpn: [http/1.1]'),
      ('type: http', 'type: socks4a, udp: true'),
      ('action: route', 'action: reject'),
      ('action: route', 'action: missing'),
      ('action: direct', 'action: direct, extra: false'),
      ('no-resolve: true', "no-resolve: 'true'"),
      ('outbound: ordered', "outbound: 'ordered,DIRECT'"),
      ('IP-CIDR,192.0.2.0/24', 'IP-CIDR,192.0.2.0/24,REJECT'),
    ]) {
      final bad = profile.replaceFirst(from, to);
      expect(
        () => ConfigConverter.validateSubscription(bad),
        throwsFormatException,
        reason: to,
      );
      expect(() => wire(bad), throwsException, reason: to);
    }
  });
  test('SRS source detection validates intact bytes and keeps the last verified copy', () async {
    final root = await Directory.systemTemp.createTemp('arcadia-srs-');
    addTearDown(() => root.delete(recursive: true));
    final valid = [
      83,
      82,
      83,
      1,
      ...zlib.encode([1, 0, 9, 1, 1, 187, 255, 0]),
    ];
    var bytes = valid;
    var validations = 0;
    final service = RuleProviderService(
      storageRoot: () async => root,
      client: MockClient((_) async => http.Response.bytes(bytes, 200)),
      srsValidator: ({required bytes, required behavior}) async {
        validations++;
        expect(behavior, 'classical');
        if (bytes.length != valid.length) {
          throw const FormatException('truncated');
        }
        expect(bytes, valid);
        return 1;
      },
    );
    addTearDown(service.dispose);
    for (final (name, suffix, format) in [
      ('by-name', '.SRS?q=1', ''),
      ('explicit', '', 'format: srs,'),
      ('signature', '', ''),
    ]) {
      bytes = valid;
      final yaml =
          '''
rule-providers:
  ports: {type: http, $format url: 'https://rules.invalid/list$suffix'}
rules:
  - {match: 'RULE-SET,ports', action: reject}
''';
      final report = await service.prepare(name, yaml);
      expect(report.entryCount, 1);
      final file = File(report.paths['ports']!);
      expect(await file.readAsBytes(), valid);
      bytes = valid.sublist(0, valid.length - 2);
      final retry = await service.prepare(name, yaml, force: true);
      expect(retry.paths, report.paths);
      expect(await file.readAsBytes(), valid);
    }
    expect(validations, 4);
  });
  test('native validation of SRS and versioned relay profiles', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(library).absolute.path),
    );
    addTearDown(RustLib.dispose);
    final version = await core.getVersion();
    final engine = ReleaseVersion.parse(version.replaceFirst('Corduit v', ''));
    if (engine.compareTo(const ReleaseVersion(0, 5, 2)) >= 0) {
      final probes = <String>[];
      ConfigConverter.validateSubscription(
        tsubasaChain,
        onTransportCheck: probes.add,
      );
      expect(await core.testConfig(configJson: probes.single), isTrue);
      expect(await core.testConfig(configJson: wire(tsubasaChain)), isTrue);
    }
    final supports051 = engine.compareTo(const ReleaseVersion(0, 5, 1)) >= 0;
    if (supports051) {
      await exerciseReleaseProtocols();
    }
    await checkShareLinks();
    await checkMixedCiphers();
    final reality = SubscriptionContent.prepare(clashReality);
    expect(await core.testConfig(configJson: wire(reality)), isTrue);
    const visionLink =
        'vless://186d9288-78d7-48a7-9415-49aca63c5cc6@vl.example:443?security=reality&type=raw&flow=xtls-rprx-vision&encryption=none&fp=chrome&sni=cover.example&pbk=3-Dh4uPk5ebn6Onq6-zt7u_w8fLz9PX29_j5-vv8_f4&sid=0012&spx=%2F';
    for (final source in [
      visionLink,
      base64Encode(utf8.encode('$visionLink#HK\n$visionLink#JP')),
      clashReality
          .replaceFirst(
            '    tls: true',
            '    tls: true\n    flow: xtls-rprx-vision\n    network: raw\n    servername: cover.example\n    udp: true',
          )
          .replaceFirst("'0011'", '0011\n      support-x25519mlkem768: true')
          .replaceFirst("rules: ['MATCH,reality-node']", '''
proxy-groups:
  - {name: 出口, type: select, proxies: [自动选择, reality-node, DIRECT]}
  - {name: 自动选择, type: url-test, proxies: [reality-node], url: 'https://probe.invalid/', interval: 300}
rules: ['DOMAIN,local.test,DIRECT', 'MATCH,出口']'''),
    ]) {
      final prepared = SubscriptionContent.prepareForImport(source);
      expect(
        await core.testConfig(configJson: prepared.transportCheck!),
        isTrue,
      );
      expect(await core.testConfig(configJson: wire(prepared.content)), isTrue);
    }
    for (final setting in [
      'fingerprint: none',
      'security: tls',
      'short-id: ff',
    ]) {
      final ambiguous = clashReality.replaceFirst(
        '    tls: true',
        '    tls: true\n    $setting',
      );
      expect(
        () => SubscriptionContent.prepare(ambiguous),
        throwsFormatException,
      );
    }
    Future<bool> accepts(String json) async {
      try {
        return await core.testConfig(configJson: json);
      } catch (_) {
        return false;
      }
    }

    for (final options in [
      'flow=xtls-rprx-vision',
      'flow=xtls-rprx-vision-udp443',
      'packetEncoding=xudp',
      'packetEncoding=packetaddr',
      'type: anytls, password: private, min-idle-session: 1, udp-over-tcp-version: 2',
      'type: gost, username: user, password: private, tls: true',
      'type: ssh, username: user, password: private, host-key: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"',
      'type: mieru, username: user, password: private, protocol: tcp',
      'type: openvpn, username: user, password: private, proto: udp',
      'type: shadowquic, username: user, password: private, sni: peer.example',
      'type: tuic, token: private, alpn: [h3], udp-relay-mode: quic',
    ]) {
      final prepared = SubscriptionContent.prepareForImport(
        options.startsWith('type:')
            ? 'proxies: [{name: private, server: private.example, port: 443, $options}]\nrules: ["MATCH,private"]'
            : 'vless://186d9288-78d7-48a7-9415-49aca63c5cc6@vl.example:443?security=tls&$options',
      );
      expect(prepared.transportCheck, isNot(contains('private')));
      final supported = await accepts(prepared.transportCheck!);
      expect(await accepts(wire(prepared.content)), supported, reason: options);
      if (version.contains('0.4.8')) {
        expect(supported, isFalse, reason: options);
      }
      if (version.contains('0.4.9')) {
        expect(supported, isTrue, reason: options);
      }
    }
    String? check;
    ConfigConverter.validateSubscription(
      r'''rules: ['NOT,((PROCESS-NAME-REGEX,^editor[0-9]{1,2})),REJECT', 'MATCH,DIRECT']''',
      onRouteCheck: (value) => check = value,
    );
    final supportsScripts = core.profileScriptsAvailable();
    final regexCheck = core.testConfig(configJson: check!);
    if (supportsScripts) {
      expect(await regexCheck, isTrue);
    } else {
      await expectLater(regexCheck, throwsA(contains('process-name-regex')));
    }
    ConfigConverter.validateSubscription(
      scriptProfile,
      onRouteCheck: (value) => check = value,
    );
    expect(await core.testConfig(configJson: check!), isTrue);
    final withMemory = port443.replaceFirst('03020100', '030201000503010001');
    ConfigConverter.validateSubscription(
      scriptProfile.replaceAll(port443, withMemory),
      onRouteCheck: (value) => check = value,
    );
    expect(await core.testConfig(configJson: check!), supportsScripts);
    expect(supportsScripts, isTrue);
    expect(await core.testConfig(configJson: wire(namedScriptProfile)), isTrue);
    // An identity transform writes no second copy into guest memory.
    const identity =
        '0061736d01000000010c0260017f017f60027f7f017e'
        '03030200010503010001071e03066d656d6f7279020005616c6c6f630000'
        '097472616e73666f726d00010a0c02040041000b05002001ad0b';
    final transformed = await core.transformProfile(
      module: Uint8List.fromList([
        for (var i = 0; i < identity.length; i += 2)
          int.parse(identity.substring(i, i + 2), radix: 16),
      ]),
      source: namedScriptProfile,
    );
    expect(await core.testConfig(configJson: wire(transformed)), isTrue);
    const policyPath = String.fromEnvironment('PROFILE_POLICY_WASM');
    if (policyPath.isNotEmpty) {
      expect(core.profileScriptsAvailable(), isTrue);
      final module = await File(policyPath).readAsBytes();
      final transformed = await core.transformProfile(
        module: module,
        source: profile,
      );
      ConfigConverter.validateSubscription(transformed);
      final document = jsonDecode(transformed) as Map;
      expect(document['allow-lan'], isFalse);
      expect(document['rule-providers'].length, greaterThan(30));
      expect(document['rules'].last, 'MATCH,漏网之鱼');
      const snapshot = String.fromEnvironment('PROFILE_POLICY_MRS_DIR');
      if (snapshot.isNotEmpty) {
        final cache = await Directory.systemTemp.createTemp('arcadia-mrs-');
        addTearDown(() => cache.delete(recursive: true));
        final providers = RuleProviderService(
          storageRoot: () async => cache,
          client: MockClient((request) async {
            final path = request.url.pathSegments;
            final folder = path[path.length - 2];
            expect(folder, anyOf('geosite', 'geoip'));
            expect(path.last, matches(r'^[A-Za-z0-9_!@-]+\.mrs$'));
            final file = File('$snapshot/$folder/${path.last}');
            return http.Response.bytes(await file.readAsBytes(), 200);
          }),
        );
        addTearDown(providers.dispose);
        final report = await providers.prepare(
          'policy',
          transformed,
          budget: null,
        );
        expect(
          report.paths.keys,
          unorderedEquals((document['rule-providers'] as Map).keys),
        );
        final full = ConfigConverter.convertClashYamlToJson(
          transformed,
          ruleProviderPaths: report.paths,
          requireCompleteRules: true,
        );
        expect(await core.testConfig(configJson: full), isTrue);
      }
      final local = Map.of(document)
        ..remove('rule-providers')
        ..['rules'] = ['MATCH,默认代理'];
      // A local-only fixture must also remove DNS references to the omitted
      // providers. Verify the full policy declared each one before pruning.
      final dns = Map.of(document['dns'] as Map);
      final filters = List<String>.from(dns['fake-ip-filter'] ?? const []);
      filters.removeWhere((filter) {
        if (!filter.startsWith('rule-set:')) return false;
        expect(document['rule-providers'], contains(filter.substring(9)));
        return true;
      });
      local['dns'] = dns..['fake-ip-filter'] = filters;
      final converted = wire(jsonEncode(local));
      final smart = (jsonDecode(converted)['outbounds'] as List).singleWhere(
        (node) => node['tag'] == '智能选择',
      );
      expect(jsonDecode(smart['options'])['strategy'], 'smart');
      expect(await core.testConfig(configJson: converted), isTrue);
      await expectLater(
        core.transformProfile(module: module, source: 'proxies: []'),
        throwsA(anything),
      );
    }
    final config = wire(profile);
    expect(
      ConfigConverter.protocolsFor(version).contains('TCP relay'),
      ConfigConverter.supportsCorduit048(version),
    );
    for (final yaml in [
      profile,
      shadowsocksChain,
      connectIpChain,
      extended,
      extended.replaceFirst(
        'version: 5',
        'version: 6, mode: default, udp: false',
      ),
      extended.replaceFirst('connect-udp', 'connect-ip'),
      extended.replaceFirst('udp: true', 'alpn: [h3]'),
      corduit048Tunnels,
      scriptProfile,
      wireGuardProfile,
      wireGuardChain,
      ikev2Chain,
      profile
          .replaceFirst(
            'type: socks5',
            'type: naiveproxy, username: reader, password: secret',
          )
          .replaceFirst('type: http', 'type: socks4a'),
    ]) {
      final check = core.testConfig(configJson: wire(yaml));
      if (ConfigConverter.supportsCorduit048(version)) {
        expect(await check, isTrue);
      } else {
        await expectLater(check, throwsA(anything));
      }
    }
    if (ConfigConverter.supportsCorduit048(version)) {
      expect(await core.testConfig(configJson: wire(quicProfile)), isTrue);
      final invalid = scriptProfile.replaceFirst(
        '200141bb03460b',
        '200141bb03100b',
      );
      expect(await core.testConfig(configJson: wire(invalid)), isFalse);
    }
    await expectLater(
      core.testConfig(configJson: config.replaceFirst('relay-chain', 'relay')),
      throwsA(contains('Legacy relay')),
    );
    if (ConfigConverter.supportsCorduit048(version)) {
      final invalid = wire(corduit048Tunnels).replaceFirst(
        '"outbound_type":"ikev2"',
        '"outbound_type":"ikev2","outbound_type":"direct"',
      );
      await expectLater(
        core.testConfig(configJson: invalid),
        throwsA(anything),
      );
    }
    final root = await Directory.systemTemp.createTemp('arcadia-srs-native-');
    addTearDown(() => root.delete(recursive: true));
    final source = File('${root.path}/names');
    final file = File('${root.path}/names.srs');
    await source.writeAsString('full:example.org\nfull:second.invalid\n');
    await encodeDomainRules(source, file, 2);
    final payload = await file.readAsBytes();
    expect(await core.validateSrs(bytes: payload, behavior: 'domain'), 2);
    await expectLater(
      core.validateSrs(bytes: payload, behavior: 'ipcidr'),
      throwsA(anything),
    );
    if (supports051) {
      final sparse = File('${root.path}/oversized.srs')
          .openSync(mode: FileMode.write);
      try {
        sparse.truncateSync((32 << 20) + 1);
      } finally {
        sparse.closeSync();
      }
      await expectLater(
        core.validateBinaryRulesFile(
          path: '${root.path}/oversized.srs',
          behavior: 'domain',
          srs: true,
        ),
        throwsA(contains('32 MiB')),
      );
    }
    final service = RuleProviderService(storageRoot: () async => root);
    addTearDown(service.dispose);
    if (engine.compareTo(const ReleaseVersion(0, 5, 3)) >= 0) {
      const predicates = [
        r'AND,((NETWORK,tcp),(DEST-PORT,80/443/8000-8099),(NOT,((DOMAIN-REGEX,^cdn[0-9]{1,3}\.test$))))',
        'OR,((PROTOCOL,QUIC),(HOSTNAME-TYPE,IPv6))',
        'PROCESS-PATH,/usr/local/bin/client',
        'PROCESS-NAME-WILDCARD,browser*',
        r'PROCESS-PATH-REGEX,^/opt/app[0-9]{1,2}$',
        'SRC-IP,192.0.2.1',
        'IP-CIDR,192.0.2.0/24,src',
        'AND,((IP-CIDR6,2001:db8::/32,no-resolve,src),(NETWORK,tcp))',
        'SRC-PORT,1024:65535',
      ];
      final profile = jsonEncode({
        'rule-providers': {
          'conditions': {
            'type': 'inline',
            'behavior': 'classical',
            'payload': predicates,
          },
        },
        'rules': ['RULE-SET,conditions,REJECT', 'MATCH,DIRECT'],
      });
      final prepared = await service.prepare('conditions', profile);
      expect(prepared.entryCount, predicates.length);
      expect(
        await File(prepared.paths.values.single).readAsLines(),
        predicates,
      );
      final config = ConfigConverter.convertClashYamlToJson(
        profile,
        ruleProviderPaths: prepared.paths,
        requireCompleteRules: true,
      );
      expect(await core.testConfig(configJson: config), true);
    }
    final yaml =
        '''
rule-providers:
  names: {type: file, behavior: domain, path: '${file.path.replaceAll('\\', '/')}'}
rules:
  - {match: 'RULE-SET,names', action: reject}
  - {match: MATCH, action: direct}
''';
    final report = await service.prepare('native', yaml, allowLocalFiles: true);
    expect(report.entryCount, 2);
    final loaded = ConfigConverter.convertClashYamlToJson(
      yaml,
      ruleProviderPaths: report.paths,
      requireCompleteRules: true,
    );
    expect(await core.testConfig(configJson: loaded), true);
    await file.writeAsBytes(payload.sublist(0, payload.length - 2));
    final warnings = <String>[];
    final retry = await service.prepare(
      'native',
      yaml,
      allowLocalFiles: true,
      force: true,
      onWarning: warnings.add,
    );
    expect(warnings, isNotEmpty);
    expect(retry.paths, report.paths);
    expect(await File(retry.paths['names']!).readAsBytes(), payload);
    await exerciseReload(version, retry.paths);
    expect(
      (await service.prepare('empty', yaml, allowLocalFiles: true)).paths,
      isEmpty,
    );
  }, skip: library.isEmpty);
}

Future<void> exerciseReleaseProtocols() async {
  final reserved = await Future.wait(
    List.generate(3, (_) => ServerSocket.bind(InternetAddress.loopbackIPv4, 0)),
  );
  final ports = reserved.map((socket) => socket.port).toList();
  await Future.wait(reserved.map((socket) => socket.close()));
  final source =
      '''
dns: {enable: false}
hosts: {origin.fixture.invalid: 127.0.0.1}
listeners:
  - {name: front, type: http, port: ${ports[0]}}
  - {tag: ss-in, type: ss, port: ${ports[1]}, cipher: 2022-blake3-aes-128-gcm, password: 'AQEBAQEBAQEBAQEBAQEBAQ==', udp: false}
  - {tag: snell-in, type: snell, port: ${ports[2]}, version: 6, psk: local-snell, udp: false}
proxies:
  - {name: ss-local, type: ss, server: 127.0.0.1, port: ${ports[1]}, cipher: 2022-blake3-aes-128-gcm, password: 'AQEBAQEBAQEBAQEBAQEBAQ==', udp: false}
  - {name: snell-local, type: snell, server: 127.0.0.1, port: ${ports[2]}, version: 6, psk: local-snell, udp: false}
  - {name: cstp-node, type: cstp, server: 192.0.2.1, port: 443, cookie: cstp-local-session}
  - {name: gpst-node, type: globalconnect, server: 192.0.2.2, port: 443, username: operator, authcookie: gpst-local-session}
  - {name: mark, type: rematch, target-rematch-name: selected, target-sub-rule: marked}
  - {name: socks-out, type: socks4a, server: 192.0.2.3, port: 1080, udp: true, udp-over-tcp: true, udp-over-tcp-version: 2}
proxy-groups:
  - {name: cstp-chain, type: relay, proxies: [cstp-node, socks-out], disable-udp: true}
  - {name: gpst-chain, type: relay, proxies: [gpst-node, socks-out], disable-udp: true}
sub-rules:
  marked: ['REMATCH-NAME,selected,ss-local']
rules: ['IN-NAME,ss-in,DIRECT', 'IN-NAME,snell-in,DIRECT', 'IN-NAME,front,mark', 'MATCH,REJECT']
''';
  expect(() => SubscriptionContent.prepare(source), throwsFormatException);
  final prepared = SubscriptionContent.prepareForImport(
    source,
    allowLocalListeners: true,
  );
  final preflight = prepared.transportCheck!;
  expect(preflight, isNot(contains('local-session')));
  expect(await core.testConfig(configJson: preflight), isTrue);
  expect(await core.testConfig(configJson: prepared.routeCheck!), isTrue);
  final nodes = ConfigConverter.parseProxyConfig(source);
  expect(
    nodes.proxies.singleWhere((node) => node.name == 'cstp-node').displayType,
    'AnyConnect · CSTP',
  );
  expect(
    nodes.proxies.singleWhere((node) => node.name == 'gpst-node').displayType,
    'GlobalProtect · GPST',
  );
  expect(
    nodes.proxyGroups.singleWhere((group) => group.name == 'GLOBAL').proxies,
    isNot(contains('mark')),
  );
  for (final (from, to) in [
    ('cookie: cstp-local-session', 'cookie: webvpn=invalid'),
    (
      'authcookie: gpst-local-session',
      'authcookie: gpst-local-session, skip-cert-verify: true',
    ),
    ('target-sub-rule: marked', 'target-sub-rule: absent'),
    ('proxies: [cstp-node, socks-out]', 'proxies: [mark, socks-out]'),
  ]) {
    expect(
      () => SubscriptionContent.prepare(
        source.replaceFirst(from, to),
        allowLocalListeners: true,
      ),
      throwsFormatException,
    );
  }
  final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:${ports[0]}';
  final origins = <HttpServer>[];
  String compile(String text) => ConfigConverter.convertClashYamlToJson(
    text,
    allowLocalListeners: true,
    requireCompleteRules: true,
    androidVpn: false,
  );
  try {
    final wire = compile(source);
    expect(await core.testConfig(configJson: wire), isTrue);
    await core.initializeCorduit(configJson: wire);
    await core.startCorduit();
    for (final path in ['ss', 'snell', 'local']) {
      if (path == 'snell') {
        await core.reloadCorduit(
          configJson: compile(
            source.replaceFirst('selected,ss-local', 'selected,snell-local'),
          ),
        );
      }
      // Keep the ports distinct while earlier tunnels finish closing. Read
      // the live tracker before sending a response on the new connection.
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      origins.add(origin);
      final routes = <String>[];
      origin.listen((request) async {
        for (final flow in await core.getActiveConnections()) {
          if (flow.destinationPort == origin.port) {
            routes.add('${flow.inboundTag}/${flow.outboundTag}');
          }
        }
        request.response.write('via ${request.uri.path}');
        await request.response.close();
      });
      // A numeric loopback address deliberately bypasses proxy routes.
      final host = path == 'local' ? '127.0.0.1' : 'origin.fixture.invalid';
      final request = await client.getUrl(
        Uri.http('$host:${origin.port}', '/$path'),
      );
      request.persistentConnection = false;
      final response = await request.close().timeout(
        const Duration(seconds: 5),
      );
      expect(response.statusCode, 200);
      expect(await utf8.decoder.bind(response).join(), 'via /$path');
      expect(
        routes,
        unorderedEquals(
          path == 'local'
              ? ['front/DIRECT']
              : ['front/$path-local', '$path-in/DIRECT'],
        ),
      );
      stdout.writeln(jsonEncode({'request': path, 'routes': routes..sort()}));
    }
  } finally {
    client.close(force: true);
    await Future.wait([
      core.stopCorduit(),
      for (final origin in origins) origin.close(force: true),
    ]);
  }
}
