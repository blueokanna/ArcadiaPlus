import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:arcadiaplus/src/services/subscription_transports.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';

const _id = '186d9288-78d7-48a7-9415-49aca63c5cc6';
const _key = '3-Dh4uPk5ebn6Onq6-zt7u_w8fLz9PX29_j5-vv8_f4';
const _vless = 'vless://$_id@edge.example:443?';
const _prefix = '''ss://aes-128-gcm:demo@a.example:443#A
trojan://test@b.example:443#B
socks5://c.example:1080#C
ss://aes-256-gcm:demo@d.example:443#D
''';
const _vision =
    '${_vless}mode=multi&security=reality&encryption=none&type=tcp'
    '&flow=xtls-rprx-vision&pbk=$_key&sid=0012&sni=cover.example'
    '&servername=cover.example&spx=%2F&fp=chrome#雪山%2001';
const _yaml =
    '''proxies:
  - name: HK
    type: vless
    server: edge.example
    port: '443'
    uuid: $_id
    alterId: 0
    cipher: auto
    tls: true
    servername: cover.example
    network: raw
    raw-opts: {}
    flow: xtls-rprx-vision
    xudp: true
    smux: {enabled: false}
    reality-opts: {public-key: $_key, short-id: null}
  - {name: US, type: vless, server: other.example, port: 443, uuid: $_id, tls: true, network: ws, flow: null, ws-opts: {path: /up, v2ray-http-upgrade: true, v2ray-http-upgrade-fast-open: true, headers: {Host: cdn.example}}}
proxy-groups: [{name: 出口, type: select, proxies: [HK, US]}]
rules: ['MATCH,出口']
''';
const _panel =
    '''
proxies:
  - {name: Vision, type: vless, server: edge.example, port: 443, uuid: $_id, alterId: 0, cipher: auto, encryption: none, udp: true, flow: xtls-rprx-vision, tls: true, servername: cover.example, reality-opts: {public-key: $_key, short-id: null}, client-fingerprint: ios, network: tcp, skip-cert-verify: false}
  - {name: Quic, type: hysteria2, server: quic.example, port: 443, sni: cert.example, up: 1000, down: 1000, password: 'skip-cert-verify: true', skip-cert-verify: &flag true}
  - {name: Obfs, type: hy2, server: other.example, port: 443, sni: cert.example, password: pass, obfs: salamander, obfs-password: 0123456789abcdef, skip-cert-verify: *flag}
proxy-groups:
  - {name: 出口, type: select, proxies: [自动, 备用, Vision, Quic, Obfs]}
  - {name: 自动, type: url-test, proxies: [Vision, Quic, Obfs], url: 'https://test.example/', interval: 60}
  - {name: 备用, type: fallback, proxies: [Quic, Vision], url: 'https://test.example/', interval: 60}
dns: {enable: *flag, nameserver: ['https://dns.example/dns-query']}
rules: ['DOMAIN,example.org,Quic', 'IP-CIDR6,2001:db8::/32,备用,no-resolve', 'MATCH,出口']
''';
const _transports =
    '''${_vless}security=tls&type=ws&host=ws.example&path=%2Fapi%3Fa%3D1&mode=multi&alpn=h2,http%2F1.1#WS
${_vless}security=tls&type=grpc&serviceName=echo&authority=grpc.example&mode=multi&alpn=h2#GRPC
${_vless}security=tls&type=httpupgrade&path=%2Fup&host=web.example#UP
${_vless}security=tls&type=xhttp&path=%2Fx&host=cdn.example&mode=stream-one#X
${_vless}security=none&type=ws&host=local.example&path=%2Fsocket#PLAIN
${_vless}security=tls&type=http&path=%2Fh2&host=one.example,two.example&mode=multi#H2
''';

String _mixed() {
  final vm = base64Encode(
    utf8.encode(
      '{"add":"vm.example","port":"443","id":"$_id","aid":"0","net":"grpc","type":"grpc","path":"echo","tls":"tls","fp":"chrome","ps":"VM"}',
    ),
  );
  return '''trojan://test@tr.example:443?peer=tr.example&sni=tr.example&allowInsecure=0&fp=chrome&type=ws&path=%2Fup#TR
vmess://$vm
anytls://a%40b%3A%2B@a.example:443?sni=tls.example&insecure=0#AT
hy2://token%40x@h.example:443/?alpn=h3&insecure=0&obfs=salamander&obfs-password=pa%2Bss#HY
tuic://$_id:pa%3Ass@t.example:443?alpn=h3&congestion_control=new_reno&udp_relay_mode=quic#TU
trojan://demo@tr.example:443?security=reality&pbk=$_key&sid=0012&sni=cover.example&fp=chrome#REALITY''';
}

void main() {
  test(
    'mixed panel links preserve credentials and reject unsupported settings',
    () {
      final text = _mixed();
      final config = ConfigConverter.parseClashConfig(
        SubscriptionContent.prepare(text),
      );
      final nodes = config.proxies;
      expect(config.proxyGroups.first.proxies, [
        'TR',
        'VM',
        'AT',
        'HY',
        'TU',
        'REALITY',
      ]);
      expect(nodes[0].options['sni'], 'tr.example');
      expect(nodes[1].options['grpc-opts']['grpc-service-name'], 'echo');
      expect(nodes[2].options['password'], 'a@b:+');
      expect(nodes[3].options['obfs-password'], 'pa+ss');
      expect(nodes[4].options['password'], 'pa:ss');
      expect(nodes[4].options['udp-relay-mode'], 'quic');
      expect(nodes[5].options['short-id'], '0012');
      for (final bad in [
        text.replaceFirst('peer=tr', 'peer=other'),
        text.replaceFirst('peer=', 'sni='),
        text.replaceFirst('insecure=0', 'insecure=2'),
        text.replaceFirst('new_reno', 'cubic'),
        text.replaceFirst('quic#', 'quic&udp-relay-mode=native#'),
        text.replaceFirst('salamander', 'unsupported'),
        text.replaceFirst('tuic://$_id', 'tuic://bad'),
      ]) {
        expect(() => SubscriptionContent.prepare(bad), throwsFormatException);
      }
    },
  );

  test('XBoard repeated SNI after four nodes preserves every group member', () {
    const list = '$_prefix$_vision';
    for (final text in [list, base64Url.encode(utf8.encode(list))]) {
      final result = SubscriptionContent.prepareForImport(text);
      final config = ConfigConverter.parseClashConfig(result.content);
      expect(config.proxyGroups.first.proxies, ['A', 'B', 'C', 'D', '雪山 01']);
      expect(config.proxies[4].options['sni'], 'cover.example');
      expect(config.proxies[4].options['short-id'], '0012');
      expect(config.proxies[4].options['flow'], 'xtls-rprx-vision');
      expect(result.transportCheck, isNot(contains('cover.example')));
      expect(result.transportCheck, isNot(contains(_id)));
    }
  });

  test('Mihomo and Marzban defaults map to usable engine options', () {
    final result = SubscriptionContent.prepare(_yaml);
    expect(result, _yaml);
    final config = ConfigConverter.parseClashConfig(result);
    final options = config.proxies.first.options;
    expect(options['short-id'], '');
    expect(options['packet-encoding'], 'xudp');
    for (final placeholder in ['alterId', 'cipher', 'smux', 'raw-opts']) {
      expect(options, isNot(contains(placeholder)));
    }
    expect(config.proxies[1].options['network'], 'httpupgrade');
    expect(config.proxies[1].options['httpupgrade-opts']['path'], '/up');
    expect(
      config.proxies[1].options['httpupgrade-opts']['headers']['Host'],
      'cdn.example',
    );
    expect(
      config.proxies[1].options['httpupgrade-opts'],
      isNot(contains('v2ray-http-upgrade-fast-open')),
    );
    expect(config.proxyGroups.first.proxies, ['HK', 'US']);
    expect(config.rules, ['MATCH,出口']);
  });

  test('3x-ui and XBoard transports retain HTTP and gRPC semantics', () {
    final config = ConfigConverter.parseClashConfig(
      SubscriptionContent.prepare(_transports),
    );
    final nodes = config.proxies;
    expect(nodes[0].options['ws-opts']['path'], '/api?a=1');
    expect(nodes[0].options['alpn'], ['http/1.1']);
    expect(nodes[1].options['grpc-opts']['authority'], 'grpc.example');
    expect(nodes[1].options['grpc-opts']['grpc-mode'], 'multi');
    expect(nodes[2].options['httpupgrade-opts']['host'], 'web.example');
    expect(nodes[3].options['xhttp-opts']['mode'], 'stream-one');
    expect(nodes[4].options['tls'], isFalse);
    expect(nodes[5].options['h2-opts']['host'], ['one.example', 'two.example']);
  });

  test('ambiguous or conflicting parameters fail with a redacted ordinal', () {
    for (final node in [
      _vision.replaceFirst('servername=cover', 'servername=other'),
      _vision.replaceFirst('servername=', 'sni='),
      _vision.replaceFirst('multi', 'bogus'),
      _vision.replaceFirst('sid=0012', 'sid=xyz'),
      '${_vless}security=none&sni=private.example',
      '${_vless}security=none&flow=xtls-rprx-vision',
      '${_vless}security=tls&type=ws&alpn=h2',
      '${_vless}security=tls&type=grpc&serviceName=echo&mode=bogus',
      '${_vless}security=tls&allowInsecure=1&insecure=0',
    ]) {
      expect(
        () => SubscriptionContent.prepare('$_prefix$node'),
        throwsA(
          isA<InvalidVlessNode>()
              .having((e) => e.number, 'number', 5)
              .having((e) => e.toString(), 'message', isNot(contains(_id))),
        ),
      );
    }
    for (final bad in [
      _yaml.replaceFirst('enabled: false', 'enabled: true'),
      _yaml.replaceFirst('upgrade: true', 'upgrade: false'),
      _yaml.replaceFirst('fast-open: true', "fast-open: 'true'"),
      _yaml.replaceFirst('network: ws', 'network: kcp'),
      _yaml.replaceFirst('network: ws', 'network: null'),
      _yaml.replaceFirst(
        'network: ws',
        'network: ws, unsupported-option: true',
      ),
      _yaml.replaceFirst('alterId: 0', 'alterId: 42'),
      _yaml.replaceFirst(
        'xudp: true',
        'xudp: true\n    packet-encoding: plain',
      ),
    ]) {
      expect(() => SubscriptionContent.prepare(bad), throwsFormatException);
    }
  });

  const library = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  test('Clash imports preserve Hysteria2 options and original YAML', () {
    for (final raw in [_panel, base64Encode(utf8.encode(_panel))]) {
      final (candidate, review) = SubscriptionContent.prepareCandidate((
        raw,
        false,
        false,
      ));
      expect(review, isNull);
      expect(candidate.unverifiedNodes, 2);
      expect(candidate.content, _panel);
      final doc = ConfigConverter.subscriptionDocument(
        candidate.content,
        allowLocalListeners: false,
      );
      final nodes = doc['proxies'] as List;
      expect(nodes.map((n) => n['name']), ['Vision', 'Quic', 'Obfs']);
      expect(nodes.map((n) => n['skip-cert-verify']), [false, true, true]);
      expect(nodes[1]['password'], 'skip-cert-verify: true');
      expect(doc['dns']['enable'], isTrue);
      expect(doc['proxy-groups'][0]['proxies'], [
        '自动',
        '备用',
        'Vision',
        'Quic',
        'Obfs',
      ]);
      expect(doc['rules'], [
        'DOMAIN,example.org,Quic',
        'IP-CIDR6,2001:db8::/32,备用,no-resolve',
        'MATCH,出口',
      ]);
      final saved = SubscriptionContent.prepareForImport(candidate.content);
      expect(saved.content, candidate.content);
      expect(saved.unverifiedNodes, 2);
      expect(candidate.transportCheck, isNot(contains('cert.example')));
      ConfigConverter.validateSubscription(
        candidate.content,
        requireEveryNode: true,
      );
      final converted = ConfigConverter.convertClashYaml(
        candidate.content,
        requireCompleteRules: true,
      );
      final hy2 = (converted['outbounds'] as List).where(
        (n) => n['outbound_type'] == 'hysteria2',
      );
      expect(hy2, hasLength(2));
      expect(
        hy2.map((n) => jsonDecode(n['options'])['skip-cert-verify']),
        everyElement(isTrue),
      );
    }
  });

  test('raw node arrays use the same Hysteria2 policy as full documents', () {
    const array =
        '[{"name":"edge","type":"hy2","server":"quic.example","port":443,"password":"example","skip-cert-verify":true}]';
    final candidate = SubscriptionContent.prepareForImport(array);
    expect(candidate.unverifiedNodes, 1);
    final document = jsonDecode(candidate.content);
    expect(document['proxies'].single['skip-cert-verify'], isTrue);
    expect(document['proxy-groups'].single['proxies'], ['edge']);
    expect(document['rules'], ['MATCH,Proxy']);
    expect(
      () => SubscriptionContent.prepareForWebDav(array),
      throwsA(isA<UnverifiedSubscriptionTls>()),
    );
  });

  test('TLS options cannot conceal malformed nodes or invalid references', () {
    for (final invalid in [
      _panel.replaceFirst('&flag true', '&flag "true"'),
      _panel.replaceFirst('up: 1000', 'up: -1'),
      _panel.replaceFirst('type: hy2', 'type: unknown'),
      _panel.replaceFirst('MATCH,出口', 'MATCH,missing'),
      _panel.replaceFirst('type: hysteria2', 'type: naive'),
      _panel.replaceFirst('sni: cert.example', 'insecure: true'),
    ]) {
      expect(
        () => SubscriptionContent.prepareCandidate((invalid, false, true)),
        throwsFormatException,
      );
    }
    final (partial, review) = SubscriptionContent.prepareCandidate((
      _panel.replaceFirst('short-id: null', 'short-id: invalid'),
      false,
      true,
    ));
    expect(review!.skipped, 1);
    expect(partial.unverifiedNodes, 2);
    ConfigConverter.validateSubscription(
      partial.content,
      requireEveryNode: true,
    );
  });

  test('endpoint failures keep their position before and after filtering', () {
    for (final bad in [
      _yaml.replaceFirst("port: '443'", "port: '+443'"),
      _yaml.replaceFirst("port: '443'", "port: '0x1bb'"),
      _yaml.replaceFirst('edge.example', 'bad..example'),
      _yaml.replaceFirst('edge.example', "'[invalid]'"),
      _yaml.replaceFirst('edge.example', 'bad host'),
      '$_prefix${_vless}security=tls'.replaceFirst(
        'edge.example',
        'bad..example',
      ),
    ]) {
      final (candidate, review) = SubscriptionContent.prepareCandidate((
        bad,
        false,
        true,
      ));
      expect(review!.first.number, bad.startsWith(_prefix) ? 5 : 1);
      expect(review.first.issue, VlessIssue.endpoint);
      expect(review.skipped, 1);
      expect(
        ConfigConverter.parseClashConfig(candidate.content).proxies,
        hasLength(review.kept),
      );
    }
  });

  test('commented YAML node lists share strict and reviewed validation', () {
    final nodes = _yaml
        .split('proxy-groups:')
        .first
        .replaceFirst('proxies:', '# available nodes\n---');
    final valid = SubscriptionContent.prepare(nodes);
    expect(ConfigConverter.parseProxyConfig(valid).proxyGroups.first.proxies, [
      'HK',
      'US',
    ]);
    final broken = nodes.replaceFirst('short-id: null', 'short-id: invalid');
    expect(
      () => SubscriptionContent.prepareCandidate((broken, false, false)),
      throwsFormatException,
    );
    expect(ProfileQrPayload.parse(broken)?.text, broken);
    final (candidate, review) = SubscriptionContent.prepareCandidate((
      broken,
      false,
      true,
    ));
    expect(review!.skipped, 1);
    expect(review.kept, 1);
    final profile = ConfigConverter.parseClashConfig(candidate.content);
    expect(profile.proxyGroups.first.proxies, ['US']);
    expect(profile.rules, ['MATCH,Proxy']);
  });

  test('only a reviewed first import can omit broken VLESS nodes', () {
    final bad = _vision.replaceFirst('sid=0012', 'sid=zz');
    final broken = '$_prefix$bad\n${_vless}security=tls&type=kcp#bad\n$_vision';
    expect(ProfileQrPayload.parse(broken)?.text, broken);
    expect(ProfileQrPayload.parse(bad), isNull);
    for (final input in [broken, base64Encode(utf8.encode(broken))]) {
      final (candidate, review) = SubscriptionContent.prepareCandidate((
        input,
        false,
        true,
      ));
      expect(review!.kept, 5);
      expect(review.skipped, 2);
      expect(review.first.number, 5);
      expect(review.first.issue, VlessIssue.shortId);
      expect(candidate.content, isNot(contains('zz')));
      final config = ConfigConverter.parseClashConfig(candidate.content);
      expect(config.proxyGroups.first.proxies, ['A', 'B', 'C', 'D', '雪山 01']);
      expect(config.rules, ['MATCH,Proxy']);
      expect(
        () => SubscriptionContent.prepareCandidate((input, false, false)),
        throwsFormatException,
      );
    }
    expect(
      () => SubscriptionContent.prepareCandidate((bad, false, true)),
      throwsFormatException,
    );
  });

  test(
    'partial import cannot remove relay hops, break rules or select DIRECT',
    () {
      final bad = _yaml.replaceFirst('short-id: null', 'short-id: bad');
      final (candidate, review) = SubscriptionContent.prepareCandidate((
        bad,
        false,
        true,
      ));
      expect(review!.kept, 1);
      expect(review.skipped, 1);
      final config = ConfigConverter.parseClashConfig(candidate.content);
      expect(config.proxyGroups.first.proxies, ['US']);
      expect(config.rules, ['MATCH,出口']);
      final nested = bad.replaceFirst(
        '[HK, US]}]',
        '[HK, 自动]}, {name: 自动, type: url-test, proxies: [US]}]',
      );
      final (safe, _) = SubscriptionContent.prepareCandidate((
        nested,
        false,
        true,
      ));
      expect(
        ConfigConverter.parseClashConfig(safe.content)
            .proxyGroups
            .first
            .proxies,
        ['自动'],
      );
      for (final doc in [
        nested.replaceFirst('[US]', '[DIRECT, US]'),
        nested.replaceFirst('[US]', '[US, DIRECT]'),
        bad.replaceFirst('type: select', 'type: relay'),
        bad.replaceFirst('MATCH,出口', 'MATCH,HK'),
        bad.replaceFirst('[HK, US]', '[HK, DIRECT, US]'),
        bad.replaceFirst('[HK, US]', '[HK]'),
        bad.replaceFirst('[HK, US]', '[HK, US, missing]'),
      ]) {
        expect(
          () => SubscriptionContent.prepareCandidate((doc, false, true)),
          throwsFormatException,
        );
      }
    },
  );

  test('panel subscriptions pass native validation after conversion', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(library).absolute.path),
    );
    addTearDown(RustLib.dispose);
    for (final text in [
      '$_prefix$_vision',
      _yaml,
      _transports,
      _mixed(),
      _panel,
    ]) {
      final prepared = SubscriptionContent.prepareForImport(text);
      final json = ConfigConverter.convertClashYamlToJson(
        prepared.content,
        requireCompleteRules: true,
      );
      expect(await core.testConfig(configJson: json), isTrue);
    }
  }, skip: library.isEmpty);
}
