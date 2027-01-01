import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

/// Decodes the converter output into the JSON map corduit will see.
Map<String, dynamic> convert(
  String yaml, {
  void Function(String)? onWarning,
  String? recursiveDnsAddress,
  Map<String, String>? ruleProviderPaths,
  DnsSettings? dnsSettings,
}) {
  return jsonDecode(
    ConfigConverter.convertClashYamlToJson(
      yaml,
      onWarning: onWarning,
      recursiveDnsAddress: recursiveDnsAddress,
      ruleProviderPaths: ruleProviderPaths,
      dnsSettings: dnsSettings,
    ),
  ) as Map<String, dynamic>;
}

/// The FFI contract carries protocol options as a JSON string.
Map<String, dynamic> optionsOf(Object? raw) =>
    jsonDecode(raw! as String) as Map<String, dynamic>;

void main() {
  group('external controller', () {
    const listener = 'mixed-port: 7897\nrules: [MATCH,DIRECT]\n';
    Map general(
      String options, {
      GeneralSettings? settings,
      List<String>? warnings,
    }) =>
        ConfigConverter.convertClashYaml(
              '$listener$options',
              generalSettings: settings,
              onWarning: warnings?.add,
            )['general']
            as Map;

    test('invalid controller credentials leave the proxy listener usable', () {
      for (final address in [
        '127.0.0.1:9090',
        '0.0.0.0:9090',
        '[::1]:9090',
        ':9090',
        '9090',
      ]) {
        for (final field in [
          '',
          'secret: null',
          "secret: ''",
          'secret: 1234',
          'secret: [token]',
          'secret: "a b"',
          'secret: "非 ASCII"',
          r'secret: "a\tb"',
        ]) {
          final warnings = <String>[];
          final output = general(
            'external-controller: "$address"\nexternal-ui: dashboard\n$field',
            warnings: warnings,
          );
          expect(output['mixed_port'], 7897);
          expect(output, isNot(contains('external_controller')));
          expect(output, isNot(contains('external_ui')));
          expect(output, isNot(contains('secret')));
          expect(warnings, contains(contains('External controller disabled')));
          expect(warnings.join(), isNot(contains('token')));
        }
      }
    });

    test('addresses and credentials travel together across settings overrides', () {
      const profile =
          'external-controller: 0.0.0.0:9090\nsecret: remote-only\nexternal-ui: from-profile';
      final local = GeneralSettings(
        externalController: 'localhost:9123',
        secret: 'local-only',
      );
      final output = general(profile, settings: local);
      expect(output['external_controller'], '127.0.0.1:9123');
      expect(output['secret'], 'local-only');
      expect(output, isNot(contains('external_ui')));
      expect(
        general(profile, settings: local.copyWith(secret: null)),
        isNot(contains('external_controller')),
      );
      final tokenOnly = local.copyWith(externalController: null);
      final subscription = general(profile, settings: tokenOnly);
      expect(subscription['external_controller'], '0.0.0.0:9090');
      expect(subscription['secret'], 'remote-only');
      expect(
        general('external-controller: 0.0.0.0:9090', settings: tokenOnly),
        isNot(contains('secret')),
      );
      expect(general('', settings: tokenOnly), isNot(contains('secret')));
      expect(
        general('', settings: local.copyWith(secret: 'old bad value')),
        isNot(contains('external_controller')),
      );
      expect(
        general(profile, settings: local.copyWith(externalController: '')),
        isNot(contains('external_controller')),
      );
    });

    test('address parsing accepts socket literals and optional bare ports', () {
      for (final raw in ['[::1]:9090', '127.0.0.1:0', ':443', '9090']) {
        final output = general(
          'external-controller: "$raw"\nsecret: "!valid~"',
        );
        expect(output['external_controller'], raw);
        expect(output['secret'], '!valid~');
      }
      expect(
        general(
          'external-controller: 9090\nsecret: valid',
        )['external_controller'],
        '9090',
      );
      for (final raw in [
        '',
        'invalid',
        '::1:9090',
        '127.0.0.1:65536',
        '127.0.0.1:-1',
        '127.0.0.1:',
        '127.0.0.1:80/',
      ]) {
        final output = general('external-controller: "$raw"\nsecret: private');
        expect(output, isNot(contains('external_controller')));
        expect(output, isNot(contains('secret')));
      }
    });
  });

  test(
    'the protocol directory sorts each runtime capability set exactly once',
    () {
      for (final version in [
        '',
        '0.4.7',
        '0.4.8',
        '0.4.9',
        '0.5.0',
        'Corduit v0.5.1',
        'Corduit v0.5.2',
      ]) {
        final names = ConfigConverter.protocolsFor(version);
        final folded = names.map((name) => name.toLowerCase()).toList();
        expect(folded, orderedEquals(folded.toList()..sort()));
        expect(folded.toSet(), hasLength(names.length));
        expect(names, containsAll(ConfigConverter.supportedProtocols));
      }
      final latest = ConfigConverter.protocolsFor('0.5.2');
      expect(
        latest,
        containsAll([
          'AnyConnect (CSTP)',
          'GlobalProtect (GPST)',
          'Shadowsocks 2022',
          'Tsubasa v2 (IP)',
        ]),
      );
      expect(
        ConfigConverter.protocolsFor('0.5.1'),
        isNot(contains('Tsubasa v2 (IP)')),
      );
      expect(
        ConfigConverter.protocolsFor('0.5.0'),
        isNot(contains('AnyConnect (CSTP)')),
      );
    },
  );

  test('desktop TUN preserves capture parameters without activating it', () {
    const source = '''
tun:
  enable: true
  stack: solidtcp
  mtu: 1360
  device: Arcadia
  auto_detect_interface: false
  interface: Ethernet
  route-exclude-address: [192.0.2.10/32, '2001:db8::10/128']
  dns-mode: hijack
  dns_hijack: ['any:53']
rules: ['MATCH,DIRECT']
''';
    final desktop = ConfigConverter.convertClashYaml(source, androidVpn: false);
    expect(desktop['general']['tun'], {
      'mtu': 1360,
      'device': 'Arcadia',
      'auto-detect-interface': false,
      'interface': 'Ethernet',
      'route-exclude-address': ['192.0.2.10/32', '2001:db8::10/128'],
      'dns-mode': 'hijack',
      'dns-hijack': ['any:53'],
    });
    final android = ConfigConverter.convertClashYaml(source, androidVpn: true);
    expect(android['general']['tun'], {
      'dns_mode': 'hijack',
      'dns_hijack': ['any:53'],
    });
    expect(
      () => ConfigConverter.convertClashYaml(
        source.replaceFirst('  dns_hijack:', '  dns-hijack: []\n  dns_hijack:'),
        androidVpn: false,
      ),
      throwsFormatException,
    );
  });

  test('IPv6 proxy literals keep the port separate', () {
    for (final host in ['[2001:db8::17]', '2001:db8::17']) {
      final profile = convert(
        "proxies: [{name: v6, type: socks5, server: '$host', port: 1080}]",
      );
      final node = (profile['outbounds'] as List).singleWhere(
        (n) => n['tag'] == 'v6',
      );
      expect(node['server'], '2001:db8::17');
      expect(node['port'], 1080);
    }
    expect(
      () => convert(
        "proxies: [{name: bad, type: http, server: '[host]', port: 80}]",
      ),
      throwsFormatException,
    );
  });

  test(
    'local rules preserve default routing and legacy provider declarations',
    () {
      const subscription = '''
proxies: [{name: remote, type: socks5, server: 192.0.2.1, port: 1080}]
rule_providers:
  upstream: {type: inline, behavior: domain, payload: ['+.example.test']}
''';
      const local = "rules: ['RULE-SET,upstream,REJECT']";
      final effective = ProfileRuleOverrides.compose((subscription, local));
      const paths = {'upstream': '/data/upstream.rules'};
      final rules =
          convert(effective, ruleProviderPaths: paths)['rules'] as List;
      expect(rules.first['payload'], 'upstream');
      expect(rules.first['outbound'], 'REJECT');
      expect(
        rules.skip(1),
        convert(subscription, ruleProviderPaths: paths)['rules'],
      );
      expect(
        () => ProfileRuleOverrides.compose((
          subscription,
          '''
rule-providers:
  upstream: {type: inline, behavior: domain, payload: ['other.test']}
''',
        )),
        throwsFormatException,
      );
    },
  );

  test('LAN listeners require complete inbound credentials', () {
    const yaml = 'mixed-port: 7897\nallow-lan: true\nbind-address: "*"\n';
    final warnings = <String>[];
    final local = convert(yaml, onWarning: warnings.add);
    expect(local['general']['allow_lan'], isFalse);
    expect(local['general']['bind_address'], '127.0.0.1');
    expect(local['inbounds'].single['listen'], '127.0.0.1');
    expect(warnings.single, contains('requires inbound authentication'));

    final lan = convert('$yaml\nauthentication: ["user:secret:part"]');
    expect(lan['general']['allow_lan'], isTrue);
    expect(lan['inbounds'].single['listen'], '0.0.0.0');
    expect(lan['general']['authentication'].single['password'], 'secret:part');
  });

  test('a successful error document is not a subscription profile', () {
    expect(
      () =>
          ConfigConverter.validateSubscription('message: Subscription expired'),
      throwsFormatException,
    );
  });
  test(
    'offline import validates rules against declared providers and nodes',
    () {
      const yaml = '''
rule-providers:
  list: {type: http, behavior: domain, url: https://example.invalid/list}
rules: ['AND,((RULE-SET,list),(NETWORK,tcp)),REJECT', 'MATCH,DIRECT']
''';
      ConfigConverter.validateSubscription(yaml);
      for (final broken in [
        yaml.replaceFirst('RULE-SET,list', 'RULE-SET,missing'),
        yaml.replaceFirst('MATCH,DIRECT', 'MATCH,missing'),
        yaml.replaceFirst('NETWORK,tcp', 'UNKNOWN,tcp'),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(broken),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'a provider with a local copy becomes a file provider for the engine',
    () {
      const yaml = '''
port: 7890
proxies: []
proxy-groups: []
rule-providers:
  proxy:
    type: http
    behavior: domain
    url: https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/proxy.txt
    path: ./ruleset/proxy.yaml
    interval: 86400
rules:
  - RULE-SET,proxy,DIRECT
  - MATCH,DIRECT
''';

      final warnings = <String>[];
      final converted = convert(
        yaml,
        onWarning: warnings.add,
        ruleProviderPaths: const {
          'proxy': '/data/rule-providers/p1/proxy.abcd.rules',
        },
      );
      final providers = converted['rule_providers'] as List<dynamic>;
      final rules = converted['rules'] as List<dynamic>;

      expect(providers, hasLength(1));
      expect(providers.single, {
        'name': 'proxy',
        'type': 'file',
        'behavior': 'domain',
        'path': '/data/rule-providers/p1/proxy.abcd.rules',
        'interval': 86400,
      });
      expect(rules.first, {
        'rule_type': 'rule_set',
        'payload': 'proxy',
        'outbound': 'DIRECT',
        'process_name': null,
      });
      expect(warnings, isEmpty);
    },
  );

  test('a provider without a local copy takes its RULE-SET rules with it', () {
    const yaml = '''
proxies: []
proxy-groups: []
rule-providers:
  proxy:
    type: http
    behavior: domain
    url: https://example.com/proxy.txt
rules:
  - RULE-SET,proxy,REJECT
  - DOMAIN,example.org,DIRECT
  - MATCH,DIRECT
''';

    final warnings = <String>[];
    final converted = convert(yaml, onWarning: warnings.add);
    final providers = converted['rule_providers'] as List<dynamic>;
    final rules = converted['rules'] as List<dynamic>;

    expect(providers, isEmpty);
    expect(rules, hasLength(2));
    expect(
      rules.map((rule) => (rule as Map)['rule_type']),
      isNot(contains('rule_set')),
    );
    expect(warnings.join('\n'), contains('proxy'));
  });

  test('Clash rule modifiers keep no-resolve and never corrupt payload', () {
    const yaml = '''
proxies: []
proxy-groups: []
rules:
  - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
  - DOMAIN-SUFFIX,example.com,DIRECT,some-future-flag
  - MATCH,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    // `no-resolve` is part of the rule's meaning — an IP rule carrying it may
    // only see an address the client supplied, and it is what lets the router
    // skip the lookup entirely — so it travels with the rule.
    expect(rules[0], {
      'rule_type': 'ip_cidr',
      'payload': '10.0.0.0/8',
      'outbound': 'DIRECT',
      'process_name': null,
      'no_resolve': true,
    });
    // A modifier this layer does not know must not leak into payload or
    // outbound: it is dropped, and the rule still means what it said.
    expect(rules[1], {
      'rule_type': 'domain_suffix',
      'payload': 'example.com',
      'outbound': 'DIRECT',
      'process_name': null,
    });
  });

  test('missing MATCH falls back to the first proxy group', () {
    const yaml = '''
proxies:
  - name: node-1
    type: socks5
    server: 127.0.0.1
    port: 1080
proxy-groups:
  - name: PROXY
    type: select
    proxies: [node-1]
rules:
  - DOMAIN-SUFFIX,cn,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    expect(rules.last, {
      'rule_type': 'match',
      'payload': '',
      'outbound': 'PROXY',
      'process_name': null,
    });
  });

  test('missing MATCH falls back to the first proxy when no group exists', () {
    const yaml = '''
proxies:
  - name: node-1
    type: socks5
    server: 127.0.0.1
    port: 1080
rules: []
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    expect(rules.last['outbound'], 'node-1');
    expect(rules[rules.length - 2], containsPair('rule_type', 'geoip'));
    expect(rules[rules.length - 2], containsPair('outbound', 'DIRECT'));
    final withDomains =
        convert(
              yaml,
              ruleProviderPaths: const {'cn': '/data/cn.rules'},
            )['rules']
            as List;
    final category = withDomains.singleWhere(
      (rule) => rule['rule_type'] == 'rule_set',
    );
    expect(category['payload'], 'cn');
    expect(category['outbound'], 'DIRECT');
    expect(withDomains.last['outbound'], 'node-1');
  });

  test('inbounds and outbounds follow the corduit FFI contract', () {
    const yaml = '''
mixed-port: 7897
proxies:
  - name: ss-1
    type: ss
    server: example.com
    port: 8388
    cipher: aes-256-gcm
    password: secret
proxy-groups:
  - name: PROXY
    type: url-test
    url: http://www.gstatic.com/generate_204
    interval: 300
    proxies: [ss-1]
rules:
  - MATCH,PROXY
''';

    final converted = convert(yaml);
    final inbounds = converted['inbounds'] as List<dynamic>;
    final outbounds = converted['outbounds'] as List<dynamic>;

    // Inbounds name their type explicitly and carry an options document.
    expect((inbounds.single as Map)['inbound_type'], 'mixed');
    expect(optionsOf((inbounds.single as Map)['options']), isEmpty);

    final ss = outbounds.firstWhere((o) => (o as Map)['tag'] == 'ss-1') as Map;
    expect(ss['outbound_type'], 'shadowsocks');
    expect(ss['server'], 'example.com');
    expect(ss['port'], 8388);

    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
    expect(group['outbound_type'], 'urltest');
    expect(group['server'], isNull);
    expect(optionsOf(group['options']), {
      'outbounds': ['ss-1'],
      'url': 'http://www.gstatic.com/generate_204',
      'interval': 300,
      'tolerance': 0,
    });
  });

  test('a url-test group forwards the probe budget the engine reads', () {
    const yaml = '''
proxies: []
proxy-groups:
  - name: AUTO
    type: url-test
    url: https://example.com/204
    interval: 120
    timeout: 4000
    tolerance: 150
    proxies: [DIRECT, REJECT]
rules:
  - MATCH,AUTO
''';

    final outbounds = convert(yaml)['outbounds'] as List<dynamic>;
    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'AUTO') as Map;

    expect(group['outbound_type'], 'urltest');
    expect(optionsOf(group['options']), {
      'outbounds': ['DIRECT', 'REJECT'],
      'url': 'https://example.com/204',
      'interval': 120,
      'timeout': 4000,
      'tolerance': 150,
    });
  });

  test('a load-balance group forwards its strategy only', () {
    const yaml = '''
proxies: []
proxy-groups:
  - name: LB
    type: load-balance
    strategy: consistent-hashing
    interval: 60
    timeout: 3000
    tolerance: 200
    proxies: [DIRECT, REJECT]
rules:
  - MATCH,LB
''';

    final outbounds = convert(yaml)['outbounds'] as List<dynamic>;
    final group = outbounds.firstWhere((o) => (o as Map)['tag'] == 'LB') as Map;
    final options = optionsOf(group['options']);

    expect(options['strategy'], 'consistent-hashing');
    expect(options['timeout'], 3000);
    // Tolerance is a url-test policy; forwarding it here would suggest a
    // hysteresis this group does not have.
    expect(options.containsKey('tolerance'), isFalse);
  });

  test('a probe option the engine cannot read is reported, not dropped', () {
    const yaml = '''
proxies: []
proxy-groups:
  - name: AUTO
    type: url-test
    timeout: "4s"
    proxies: [DIRECT]
rules:
  - MATCH,AUTO
''';

    final warnings = <String>[];
    final outbounds =
        convert(yaml, onWarning: warnings.add)['outbounds'] as List<dynamic>;
    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'AUTO') as Map;

    expect(optionsOf(group['options']).containsKey('timeout'), isFalse);
    expect(warnings.join('\n'), contains('timeout'));
  });

  test('protocol options travel as a JSON string with Clash keys', () {
    const yaml = '''
proxies:
  - name: ss-1
    type: ss
    server: example.com
    port: 8388
    cipher: aes-256-gcm
    password: secret
    udp: true
rules: []
''';

    final outbounds = convert(yaml)['outbounds'] as List<dynamic>;
    final ss = outbounds.firstWhere((o) => (o as Map)['tag'] == 'ss-1') as Map;

    expect(optionsOf(ss['options']), {
      'cipher': 'aes-256-gcm',
      'password': 'secret',
      'udp': true,
    });
  });

  test('node list and runtime agree on Corduit FFI protocols and groups', () {
    const yaml = '''
proxies:
  - {name: hy1, type: hysteria, server: example.com, port: 8443}
  - {name: legacy, type: ssr, server: example.com, port: 8388}
  - {name: snell1, type: snell, server: example.com, port: 443}
  - name: usable
    tag: another-name
    type: socks5
    server: localhost
    port: '1080'
    password: secret
    metadata: {tag: nested}
proxy-groups:
  - {name: manual, type: select, proxies: [hy1, legacy, snell1, usable]}
rules: ["MATCH,manual"]
''';
    final nodes = ConfigConverter.parseProxyConfig(yaml);
    expect(nodes.proxies.single.name, 'usable');
    expect(nodes.proxies.single.options, isEmpty);
    expect(nodes.rules, isEmpty);
    final profile = jsonDecode(
      ConfigConverter.convertClashYamlToJson(yaml, requireCompleteRules: true),
    ) as Map;
    final outbounds = <String, dynamic>{
      for (final item in profile['outbounds'] as List) item['tag']: item,
    };
    expect(outbounds.keys, ['DIRECT', 'REJECT', 'usable', 'manual', 'GLOBAL']);
    expect(optionsOf(outbounds['usable']['options']), {
      'password': 'secret',
      'metadata': {'tag': 'nested'},
    });
    for (final group in nodes.proxyGroups) {
      expect(group.proxies, ['usable']);
      expect(
        optionsOf(outbounds[group.name]['options'])['outbounds'],
        group.proxies,
      );
    }
  });

  test('a Shadowsocks node carrying a known plugin keeps it', () {
    // shadow-tls is one of the SIP003 plugins the engine implements, so the
    // node must survive the converter with its plugin and plugin-opts intact.
    const yaml = '''
proxies:
  - name: st-node
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: shadow-tls
    plugin-opts:
      host: www.bing.com
      password: tls-secret
      version: 3
  - name: ok-node
    type: ss
    server: example.com
    port: 8389
    cipher: aes-128-gcm
    password: secret
proxy-groups:
  - name: PROXY
    type: select
    proxies: [st-node, ok-node]
rules: []
''';

    final warnings = <String>[];
    final converted = convert(yaml, onWarning: warnings.add);
    final outbounds = converted['outbounds'] as List<dynamic>;

    final node =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'st-node') as Map;
    expect(node['outbound_type'], 'shadowsocks');
    expect(optionsOf(node['options']), {
      'cipher': 'aes-128-gcm',
      'password': 'secret',
      'plugin': 'shadow-tls',
      'plugin-opts': {
        'host': 'www.bing.com',
        'password': 'tls-secret',
        'version': 3,
      },
    });
    expect(warnings.where((w) => w.contains('shadow-tls')), isEmpty);

    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
    expect(optionsOf(group['options'])['outbounds'], ['st-node', 'ok-node']);
  });

  test(
    'a Shadowsocks node carrying an unknown plugin is refused, plugin named',
    () {
      const yaml = '''
proxies:
  - name: kcp-node
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: kcptun
  - name: ok-node
    type: ss
    server: example.com
    port: 8389
    cipher: aes-128-gcm
    password: secret
proxy-groups:
  - name: PROXY
    type: select
    proxies: [kcp-node, ok-node]
rules: []
''';

      final warnings = <String>[];
      final converted = convert(yaml, onWarning: warnings.add);
      final outbounds = converted['outbounds'] as List<dynamic>;

      expect(outbounds.where((o) => (o as Map)['tag'] == 'kcp-node'), isEmpty);
      expect(warnings.any((w) => w.contains('kcptun')), isTrue);

      final group =
          outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
      expect(optionsOf(group['options'])['outbounds'], ['ok-node']);
    },
  );

  test('plugin flavours the engine would refuse are dropped by name', () {
    const yaml = '''
proxies:
  - name: v2ray-quic
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: v2ray-plugin
    plugin-opts:
      mode: quic
  - name: v2ray-upgrade
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: v2ray-plugin
    plugin-opts:
      v2ray-http-upgrade: true
  - name: obfs-quic
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: obfs
    plugin-opts:
      mode: quic
  - name: st-v2
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: shadow-tls
    plugin-opts:
      host: www.bing.com
      password: tls-secret
      version: 2
  - name: st-nohost
    type: ss
    server: example.com
    port: 8388
    cipher: aes-128-gcm
    password: secret
    plugin: shadow-tls
    plugin-opts:
      password: tls-secret
  - name: ok-node
    type: ss
    server: example.com
    port: 8389
    cipher: aes-128-gcm
    password: secret
    plugin: v2ray-plugin
    plugin-opts:
      mode: websocket
      tls: true
proxy-groups:
  - name: PROXY
    type: select
    proxies: [v2ray-quic, v2ray-upgrade, obfs-quic, st-v2, st-nohost, ok-node]
rules: []
''';

    final warnings = <String>[];
    final converted = convert(yaml, onWarning: warnings.add);
    final outbounds = converted['outbounds'] as List<dynamic>;
    final tags = outbounds.map((o) => (o as Map)['tag']).toSet();

    for (final dropped in const [
      'v2ray-quic',
      'v2ray-upgrade',
      'obfs-quic',
      'st-nohost',
    ]) {
      expect(
        tags.contains(dropped),
        isFalse,
        reason: '$dropped must be dropped',
      );
      expect(
        warnings.any((w) => w.contains(dropped)),
        isTrue,
        reason: '$dropped must be reported by name',
      );
    }

    expect(tags.contains('ok-node'), isTrue);
    // The reasons stay specific, not one generic line for all of them.
    expect(warnings.any((w) => w.contains('v2ray-http-upgrade')), isTrue);
    expect(warnings.any((w) => w.contains('http and tls only')), isTrue);
    expect(tags, contains('st-v2'));

    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
    expect(optionsOf(group['options'])['outbounds'], ['st-v2', 'ok-node']);
  });

  test('Shadowsocks 2022 requires valid user and identity keys', () {
    const yaml = '''
proxies:
  - name: ss2022-node
    type: ss
    server: example.com
    port: 8388
    cipher: 2022-blake3-aes-256-gcm
    password: secret
  - name: typo-node
    type: ss
    server: example.com
    port: 8389
    cipher: aes-256-gcm-mistyped
    password: secret
  - name: ss2022-valid
    type: ss
    server: example.com
    port: 8394
    cipher: 2022-blake3-aes-128-gcm
    password: 'AQEBAQEBAQEBAQEBAQEBAQ==:AgICAgICAgICAgICAgICAg'
  - name: alias-node
    type: ss
    server: example.com
    port: 8390
    cipher: aead_chacha20_poly1305
    password: secret
  - name: method-node
    type: ss
    server: example.com
    port: 8391
    method: aes-128-gcm
    password: secret
  - name: default-node
    type: ss
    server: example.com
    port: 8392
    password: secret
proxy-groups:
  - name: PROXY
    type: select
    proxies: [ss2022-node, typo-node, alias-node, method-node, default-node, ss2022-valid]
rules: []
''';

    final warnings = <String>[];
    final converted = convert(yaml, onWarning: warnings.add);
    final outbounds = converted['outbounds'] as List<dynamic>;
    final tags = outbounds.map((o) => (o as Map)['tag']).toList();

    expect(tags, isNot(contains('ss2022-node')));
    expect(tags, isNot(contains('typo-node')));
    expect(warnings.any((w) => w.contains('Shadowsocks 2022')), isTrue);
    expect(warnings.any((w) => w.contains('aes-256-gcm-mistyped')), isTrue);

    // The `aead_` alias, the `method` spelling and a missing cipher all
    // reach the engine, which builds each of them.
    expect(tags, contains('alias-node'));
    expect(tags, contains('method-node'));
    expect(tags, contains('default-node'));

    final group =
        outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
    expect(optionsOf(group['options'])['outbounds'], [
      'alias-node',
      'method-node',
      'default-node',
      'ss2022-valid',
    ]);
  });

  test('WireGuard requires a core with interoperable handshakes', () {
    expect(
      ConfigConverter.protocolsFor('Corduit v0.4.7'),
      isNot(contains('WireGuard')),
    );
    expect(
      ConfigConverter.protocolsFor('Corduit v0.4.8'),
      contains('WireGuard'),
    );
    expect(
      ConfigConverter.supportedProtocols,
      containsAll(<String>[
        'Shadowsocks',
        'VMess',
        'VLESS',
        'Trojan',
        'Hysteria2',
        'TUIC',
        'HTTP / HTTPS',
        'SOCKS5',
      ]),
    );
  });

  test('Tsubasa preserves dual-stack endpoints and isolates validation credentials', () {
    const source = '''
proxies:
  - {name: tunnel, type: tsubasa, server: '[2001:db8::8]', port: 15300, password: private-token, ip: 10.9.0.2, ipv6: 'fd09::2', mtu: 1280, udp: true}
rules: ['MATCH,tunnel']
''';
    final probes = <String>[];
    ConfigConverter.validateSubscription(
      source,
      requireEveryNode: true,
      onTransportCheck: probes.add,
    );
    expect(probes.single, contains('tsubasa'));
    for (final value in [
      'private-token',
      '2001:db8::8',
      '10.9.0.2',
      'fd09::2',
    ]) {
      expect(probes.single, isNot(contains(value)));
    }
    final proxy = ConfigConverter.parseProxyConfig(source).proxies.single;
    expect(proxy.displayType, 'Tsubasa');
    expect(proxy.options, isNot(contains('password')));
    final node = (convert(source)['outbounds'] as List).singleWhere(
      (v) => v['tag'] == 'tunnel',
    );
    expect(node['outbound_type'], 'tsubasa');
    expect(node['server'], '2001:db8::8');
    expect(node['port'], 15300);
    expect(optionsOf(node['options']), {
      'password': 'private-token',
      'ip': '10.9.0.2',
      'ipv6': 'fd09::2',
      'mtu': 1280,
    });
    ConfigConverter.validateSubscription(
      source.replaceFirst("ipv6: 'fd09::2', mtu: 1280", 'mtu: 576'),
    );
    ConfigConverter.validateSubscription(
      source.replaceFirst('ip: 10.9.0.2, ', ''),
    );
    for (final invalid in [
      source.replaceFirst('password: private-token, ', ''),
      source.replaceFirst("ip: 10.9.0.2, ipv6: 'fd09::2', ", ''),
      source.replaceFirst('10.9.0.2', '10.9.0.2/32'),
      source.replaceFirst('10.9.0.2', '127.0.0.1'),
      source.replaceFirst('15300', '65536'),
      source.replaceFirst('[2001:db8::8]', 'user@server'),
      for (final ip in [
        '::',
        'fe80::1',
        'fd09::2%1',
        '::ffff:10.0.0.1',
        'ff02::1',
        '10.0.0.1',
      ])
        source.replaceFirst('fd09::2', ip),
      for (final mtu in ['1279', '1501', 'true'])
        source.replaceFirst('1280', mtu),
      for (final value in [
        'udp: false',
        'streams: true',
        'fec: 1',
        'multipath: true',
      ])
        source.replaceFirst('udp: true', value),
    ]) {
      expect(
        () => ConfigConverter.validateSubscription(invalid),
        throwsFormatException,
      );
    }
  });

  test('Corduit 0.4.8 tunnel outbounds and aliases survive conversion', () {
    const yaml = '''
proxies:
  - {name: ike, type: ike, server: 192.0.2.10, auth: psk, psk: shared-secret, request-internal-ip: false}
  - {name: secure, type: sstp, server: sstp.example.com, username: reader, password: secret, auth: pap, sni: sstp.example.com}
  - {name: control, type: ts, auth-key: tskey-test, control-url: https://control.example.com, hostname: arcadia, advertiseExitNode: false}
  - {name: mesh, type: et, peer: tcp://mesh.example.com:11010, network-name: arcadia, network-secret: shared-secret, secure-mode: true, peer-id: 7, mtu: 1380, protocol: tcp}
  - {name: shadow, type: shadow-tls, server: shadow.example.com, port: 443, sni: shadow.example.com, password: secret}
rules: ['MATCH,REJECT']
''';

    ConfigConverter.validateSubscription(yaml);
    final converted = convert(yaml);
    final outbounds = converted['outbounds'] as List<dynamic>;
    final byTag = <String, Map>{
      for (final outbound in outbounds)
        (outbound as Map)['tag'] as String: outbound,
    };
    expect(byTag['ike']!['outbound_type'], 'ikev2');
    expect(byTag['ike']!['port'], 500);
    expect(byTag['secure']!['outbound_type'], 'sstp');
    expect(byTag['secure']!['port'], 443);
    expect(byTag['control']!['outbound_type'], 'tailscale');
    expect(byTag['mesh']!['outbound_type'], 'easytier');
    expect(byTag['shadow']!['outbound_type'], 'shadowtls');
    expect(optionsOf(byTag['ike']!['options'])['request-internal-ip'], false);
    expect(optionsOf(byTag['secure']!['options'])['auth'], 'pap');
    expect(
      optionsOf(byTag['control']!['options'])['advertise-exit-node'],
      false,
    );
    expect(optionsOf(byTag['mesh']!['options'])['peer-id'], 7);

    final parsed = ConfigConverter.parseProxyConfig(yaml);
    expect(parsed.proxies.map((proxy) => proxy.displayType), [
      'IKEv2',
      'SSTP',
      'Tailscale',
      'EasyTier',
      'ShadowTLS',
    ]);
    expect(parsed.proxies.every((proxy) => !proxy.supportsHttpProbe), isTrue);
  });

  test(
    'IKEv2 keeps local key paths and requires inline PEM in subscriptions',
    () {
      const yaml = '''
proxies:
  - name: ike
    type: ikev2
    server: vpn.example.com
    auth: cert
    client-cert: &cert |
      -----BEGIN CERTIFICATE-----
      test-fixture
      -----END CERTIFICATE-----
    client-key: /configured/client.key
    ca-cert: *cert
rules: ["MATCH,ike"]
''';
      expect(
        () => ConfigConverter.validateSubscription(yaml),
        throwsFormatException,
      );
      final portable = yaml.replaceFirst('/configured/client.key', '''|
      -----BEGIN PRIVATE KEY-----
      key-fixture
      -----END PRIVATE KEY-----''');
      ConfigConverter.validateSubscription(portable);
      ConfigConverter.validateSubscription(yaml, allowLocalListeners: true);
      expect(
        () => ConfigConverter.validateSubscription(
          yaml.replaceFirst('rules:', '''  - {name: extra, type: trojan, server: test.example, port: 443, password: test, tls-insecure: true}
rules:'''),
          allowLocalListeners: true,
        ),
        throwsFormatException,
      );
      expect(() => convert(yaml), throwsFormatException);
      final remote = (convert(portable)['outbounds'] as List).firstWhere(
        (item) => item['tag'] == 'ike',
      );
      expect(
        optionsOf(remote['options'])['client-key'],
        contains('\nkey-fixture\n'),
      );
      final local = ConfigConverter.convertClashYaml(
        yaml,
        allowLocalListeners: true,
      );
      final ike = (local['outbounds'] as List).firstWhere(
        (item) => item['tag'] == 'ike',
      );
      expect(optionsOf(ike['options'])['client-key'], '/configured/client.key');
      expect(
        optionsOf(ike['options'])['client-cert'],
        contains('\ntest-fixture\n'),
      );
    },
  );

  test('Corduit version capabilities accept later compatible releases', () {
    expect(ConfigConverter.supportsCorduit048('Corduit v0.4.7'), isFalse);
    expect(ConfigConverter.supportsCorduit048('Corduit v0.4.8'), isTrue);
    expect(ConfigConverter.supportsCorduit048('Corduit v0.4.9'), isTrue);
    expect(ConfigConverter.supportsCorduit048('Corduit v0.5.0'), isTrue);
    expect(ConfigConverter.supportsCorduit048('unknown'), isFalse);
  });

  test(
    'protocols corduit cannot build are dropped and references rewritten',
    () {
      const yaml = '''
proxies:
  - name: quic-node
    type: quic
    server: example.com
    port: 443
    password: secret
  - name: ok-node
    type: trojan
    server: example.com
    port: 443
    password: secret
proxy-groups:
  - name: PROXY
    type: select
    proxies: [quic-node, ok-node]
rules:
  - DOMAIN-SUFFIX,example.com,quic-node
  - MATCH,PROXY
''';

      final warnings = <String>[];
      final converted = convert(yaml, onWarning: warnings.add);
      final outbounds = converted['outbounds'] as List<dynamic>;
      final rules = converted['rules'] as List<dynamic>;

      expect(outbounds.where((o) => (o as Map)['tag'] == 'quic-node'), isEmpty);

      final group =
          outbounds.firstWhere((o) => (o as Map)['tag'] == 'PROXY') as Map;
      expect(optionsOf(group['options'])['outbounds'], ['ok-node']);

      expect((rules.first as Map)['outbound'], 'DIRECT');
      expect(warnings, isNotEmpty);
    },
  );

  test('a geosite category nothing supplies is skipped', () {
    const yaml = '''
proxies: []
proxy-groups: []
rules:
  - GEOSITE,category-ads-all,DIRECT
  - MATCH,DIRECT
''';

    final warnings = <String>[];
    final rules =
        convert(yaml, onWarning: warnings.add)['rules'] as List<dynamic>;

    expect(rules, hasLength(1));
    expect((rules.single as Map)['rule_type'], 'match');
    expect(warnings.join('\n'), contains('category-ads-all'));
  });

  test('a running recursive resolver leads the nameserver list', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
proxies: []
proxy-groups: []
rules: []
''';

    final dns =
        convert(yaml, recursiveDnsAddress: '127.0.0.1:5353')['dns'] as Map;

    expect(dns['nameservers'], ['127.0.0.1:5353', '1.1.1.1']);
  });

  test('appended platform resolvers follow the configured ones, once each', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
proxies: []
proxy-groups: []
rules: []
''';

    final dns =
        jsonDecode(
              ConfigConverter.convertClashYamlToJson(
                yaml,
                systemDnsServers: const ['192.168.1.1', '1.1.1.1'],
              ),
            )['dns']
            as Map;

    expect(dns['nameservers'], ['1.1.1.1', '192.168.1.1']);
  });

  test('platform resolvers stay behind a local recursive resolver', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
proxies: []
proxy-groups: []
rules: []
''';

    final dns =
        jsonDecode(
              ConfigConverter.convertClashYamlToJson(
                yaml,
                recursiveDnsAddress: '127.0.0.1:5353',
                systemDnsServers: const ['192.168.1.1'],
              ),
            )['dns']
            as Map;

    expect(dns['nameservers'], ['127.0.0.1:5353', '1.1.1.1', '192.168.1.1']);
  });

  test('routed and concurrent DNS retain their exact encrypted group', () {
    const yaml = '''
dns:
  nameserver: ['https://192.0.2.53/dns-query', 'quic://192.0.2.54']
  encrypted-dns-follow-outbound-mode: true
  concurrent_encrypted_dns: true
  use-local-host-item-for-proxy: true
  ipv6: false
rules: ['MATCH,DIRECT']
''';
    final dns = jsonDecode(
      ConfigConverter.convertClashYamlToJson(
        yaml,
        systemDnsServers: const ['192.168.1.1'],
        recursiveDnsAddress: '127.0.0.1:5353',
      ),
    )['dns'];
    expect(dns['nameservers'], [
      'https://192.0.2.53/dns-query',
      'quic://192.0.2.54',
    ]);
    expect(dns['encrypted_dns_follow_outbound_mode'], true);
    expect(dns['concurrent_encrypted_dns'], true);
    expect(dns['use_local_host_item_for_proxy'], true);
    expect(dns['ipv6'], false);
    for (final invalid in [
      'ipv6: 1',
      'ipv6: false\n  concurrent-encrypted-dns: true',
      'use-hosts: false',
      'fallback: [192.0.2.1]',
      'dnssec: true',
    ]) {
      expect(
        () => convert(yaml.replaceFirst('ipv6: false', invalid)),
        throwsFormatException,
      );
    }
    expect(
      () => convert(yaml.replaceFirst('quic://192.0.2.54', '192.0.2.54')),
      throwsFormatException,
    );
  });

  test('scalar dns entries survive as single-element lists', () {
    const yaml = '''
dns:
  nameserver: 223.5.5.5
  fallback: 8.8.4.4
  nameserver-policy:
    +.example.com: tcp://10.0.0.1:8080
proxies: []
proxy-groups: []
rules: []
''';

    final dns = convert(yaml)['dns'] as Map;

    expect(dns['nameservers'], ['223.5.5.5']);
    expect(dns['fallback'], ['8.8.4.4']);
    expect(dns['nameserver_policy'], {
      '+.example.com': ['tcp://10.0.0.1:8080'],
    });
  });

  test('overriding DNS keeps the node policy and the bootstrap chain', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
  default-nameserver: [114.114.114.114]
  nameserver-policy:
    +.nodes.example: tcp://policy.example:8080
proxies: []
proxy-groups: []
rules: []
''';

    final dns =
        convert(
              yaml,
              dnsSettings: DnsSettings(
                preferEncryptedDns: false,
                overrideDns: true,
                nameservers: const ['223.5.5.5'],
                bootstrap: const ['119.29.29.29'],
              ),
            )['dns']
            as Map;

    // The app's own servers replace the profile's…
    expect(dns['nameservers'], ['223.5.5.5']);
    // …but the two parts of the profile's section that exist to make servers
    // *reachable* stay in force: the per-domain policy that resolves the
    // subscription's node domains, and the bootstrap resolvers for upstreams
    // that are named by a host name. The app's bootstrap leads, because it is
    // the user's answer to a network that will not resolve the upstreams.
    expect(dns['nameserver_policy'], {
      '+.nodes.example': ['tcp://policy.example:8080'],
    });
    expect(dns['default_nameserver'], ['119.29.29.29', '114.114.114.114']);
  });

  test('fake-ip range, filter, cache size and hosts reach the engine', () {
    const yaml = '''
dns:
  enhanced-mode: fake-ip
  fake-ip-range: 198.19.0.0/16
  fake-ip-filter: ['+.lan', 'time.example']
  cache-size: 4096
  hosts:
    static.example: 203.0.113.9
    listed.example: ['203.0.113.10', '203.0.113.11']
proxies: []
proxy-groups: []
rules: []
''';

    final dns = convert(yaml)['dns'] as Map;

    expect(dns['fake_ip_range'], '198.19.0.0/16');
    expect(dns['fake_ip_filter'], ['+.lan', 'time.example']);
    expect(dns['cache_size'], 4096);
    expect(dns['hosts'], {
      'static.example': '203.0.113.9',
      'listed.example': '203.0.113.10,203.0.113.11',
    });
  });

  test('a profile without these keys leaves them to the engine defaults', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
proxies: []
proxy-groups: []
rules: []
''';

    final dns = convert(yaml)['dns'] as Map;

    // Absent rather than sent as a zero value: an empty range or a cache size of
    // zero would replace the engine's own defaults with something unusable.
    expect(dns.containsKey('fake_ip_range'), isFalse);
    expect(dns.containsKey('fake_ip_filter'), isFalse);
    expect(dns.containsKey('cache_size'), isFalse);
    expect(dns.containsKey('hosts'), isFalse);
  });

  test('the general section carries only what the engine reads', () {
    const yaml = '''
port: 7890
socks-port: 7891
mixed-port: 7892
redir-port: 7893
tproxy-port: 7894
bind-address: 127.0.0.1
proxies: []
proxy-groups: []
rules: []
''';

    final general = convert(yaml)['general'] as Map;
    expect(general.containsKey('port'), isFalse);
    expect(general.containsKey('redir_port'), isFalse);
    expect(general.containsKey('tproxy_port'), isFalse);
    expect(general['socks_port'], 7891);
    expect(general['mixed_port'], 7892);
    expect(general['bind_address'], '127.0.0.1');
  });

  test('a transparent-proxy port says it is unsupported', () {
    const yaml = '''
redir-port: 7893
proxies: []
proxy-groups: []
rules: []
''';

    final warnings = <String>[];
    convert(yaml, onWarning: warnings.add);

    expect(
      warnings.any((w) => w.contains('redir-port') && w.contains('no effect')),
      isTrue,
      reason: 'a setting with no implementation must say so: $warnings',
    );
  });

  test('a cache size of zero counts as absent', () {
    const yaml = '''
dns:
  cache-size: 0
proxies: []
proxy-groups: []
rules: []
''';

    expect((convert(yaml)['dns'] as Map).containsKey('cache_size'), isFalse);
  });

  test(
    'an unsupported Fake-IP pool uses real answers and keeps strict DNS',
    () {
      for (final range in ['not-a-cidr', '198.18.0.0/25', 'fd00::/16']) {
        final warnings = <String>[];
        final dns =
            convert(
                  "dns: {fake-ip-range: '$range', nameserver: [1.1.1.1]}",
                  dnsSettings: DnsSettings(requireEncryptedDns: true),
                  onWarning: warnings.add,
                )['dns']
                as Map;
        expect(dns['fake_ip_range'], isNull);
        expect(dns['enhanced_mode'], 'normal');
        expect(dns['nameservers'], ['https://1.1.1.1/dns-query']);
        expect(
          warnings.any((warning) => warning.contains('use Redir-Host')),
          isTrue,
        );
      }
    },
  );

  test('Fake-IP falls back when the tunnel excludes its pool', () {
    final desktop = ConfigConverter.convertClashYaml('''
tun: {auto-route: true, route-exclude-address: [198.18.1.0/24]}
dns: {fake-ip-range: '198.18.0.1/16'}
''', androidVpn: false);
    expect(desktop['dns']['enhanced_mode'], 'normal');
    final android = ConfigConverter.convertClashYaml(
      "dns: {fake-ip-range: '192.168.10.1/24'}",
      androidVpn: true,
    );
    expect(android['dns']['enhanced_mode'], 'normal');
    final captured = ConfigConverter.convertClashYaml(
      "dns: {fake-ip-range: '192.168.10.1/24'}",
      androidVpn: true,
      dnsSettings: DnsSettings(requireEncryptedDns: true),
    );
    expect(captured['dns']['enhanced_mode'], 'fake-ip');
  });

  test('a profile without a DNS mode defaults to Fake-IP', () {
    const yaml = '''
dns:
  nameserver: [1.1.1.1]
proxies: []
proxy-groups: []
rules: []
''';

    expect((convert(yaml)['dns'] as Map)['enhanced_mode'], 'fake-ip');
  });

  test('every spelling of the DNS mode lands on the engine word', () {
    Map<String, dynamic> dnsOf(String mode) {
      final yaml =
          '''
dns:
  enhanced-mode: $mode
proxies: []
proxy-groups: []
rules: []
''';
      return convert(yaml)['dns'] as Map<String, dynamic>;
    }

    for (final mode in ['redir-host', 'REDIR-HOST', 'redir_host', 'redir']) {
      expect(dnsOf(mode)['enhanced_mode'], 'normal', reason: mode);
    }
    for (final mode in ['fake-ip', 'fakeip', 'FAKE-IP']) {
      expect(dnsOf(mode)['enhanced_mode'], 'fake-ip', reason: mode);
    }

    final warnings = <String>[];
    const unknown = '''
dns:
  enhanced-mode: host-redirect
proxies: []
proxy-groups: []
rules: []
''';
    final dns =
        convert(unknown, onWarning: warnings.add)['dns']
            as Map<String, dynamic>;
    expect(dns['enhanced_mode'], 'normal');
    expect(warnings, hasLength(1));
    expect(warnings.single, contains('host-redirect'));
  });

  test('the routing mode is folded to the engine vocabulary', () {
    Map<String, dynamic> generalOf(String mode) {
      final yaml =
          '''
mode: $mode
proxies: []
proxy-groups: []
rules: []
''';
      return convert(yaml)['general'] as Map<String, dynamic>;
    }

    // Subscriptions write `Rule`, `GLOBAL`, and the like; the engine's
    // vocabulary is exact and it rejects the whole document over one word.
    expect(generalOf('Rule')['mode'], 'rule');
    expect(generalOf('GLOBAL')['mode'], 'global');
    expect(generalOf('direct')['mode'], 'direct');

    final warnings = <String>[];
    final general =
        convert('''
mode: script
proxies: []
proxy-groups: []
rules: []
''', onWarning: warnings.add)['general']
            as Map<String, dynamic>;
    expect(general['mode'], 'rule');
    expect(warnings.any((w) => w.contains('script')), isTrue);
  });

  test('the log level is folded to the engine vocabulary', () {
    Map<String, dynamic> generalOf(String level) {
      final yaml =
          '''
log-level: $level
proxies: []
proxy-groups: []
rules: []
''';
      return convert(yaml)['general'] as Map<String, dynamic>;
    }

    expect(generalOf('INFO')['log_level'], 'info');
    expect(generalOf('warn')['log_level'], 'warning');
    expect(generalOf('Debug')['log_level'], 'debug');
  });

  test('an explicit mode still wins over the default', () {
    const yaml = '''
dns:
  enhanced-mode: fake-ip
proxies: []
proxy-groups: []
rules: []
''';

    expect((convert(yaml)['dns'] as Map)['enhanced_mode'], 'fake-ip');
  });

  test('fake-ip-ttl is forwarded, and zero counts as absent', () {
    const withTtl = '''
dns:
  fake-ip-ttl: 1
proxies: []
proxy-groups: []
rules: []
''';
    expect((convert(withTtl)['dns'] as Map)['fake_ip_ttl'], 1);

    const zeroTtl = '''
dns:
  fake-ip-ttl: 0
proxies: []
proxy-groups: []
rules: []
''';
    expect(
      (convert(zeroTtl)['dns'] as Map).containsKey('fake_ip_ttl'),
      isFalse,
    );
  });

  test('default-nameserver and fallback-filter travel with the profile', () {
    const yaml = '''
dns:
  default-nameserver: [223.5.5.5]
  fallback:
    - tls://1.1.1.1
  fallback-filter:
    geoip: true
    geoip-code: US
    ipcidr: [240.0.0.0/4]
    domain: [example.com]
proxies: []
proxy-groups: []
rules: []
''';

    final dns = convert(yaml)['dns'] as Map;

    // `default-nameserver` bootstraps an upstream named by hostname, and the
    // filter decides when an answer is suspect; both are profile knowledge the
    // app's own DNS screen cannot express, so both pass through unchanged.
    expect(dns['default_nameserver'], ['223.5.5.5']);
    expect(dns['fallback'], ['tls://1.1.1.1']);
    expect(dns['fallback_filter'], {
      'geoip': true,
      'geoip_code': 'US',
      'ipcidr': ['240.0.0.0/4'],
      'domain': ['example.com'],
    });
  });

  test('use-hosts: false keeps the hosts table out of the config', () {
    const yaml = '''
dns:
  use-hosts: false
  hosts:
    static.example: 203.0.113.9
proxies: []
proxy-groups: []
rules: []
''';

    final dns = convert(yaml)['dns'] as Map;
    expect(dns['use_hosts'], false);
    expect(dns.containsKey('hosts'), isFalse);
  });

  test(
    'a GEOSITE category uses its own data alongside a namesake provider',
    () {
      const yaml = '''
proxies: []
proxy-groups: []
rule-providers:
  cn:
    type: http
    behavior: domain
    url: https://example.com/cn.txt
rules:
  - GEOSITE,cn,DIRECT
  - GEOSITE,geolocation-!cn,REJECT
  - MATCH,DIRECT
''';

      final warnings = <String>[];
      final rules =
          convert(
                yaml,
                onWarning: warnings.add,
                ruleProviderPaths: const {
                  'cn': '/data/custom.txt',
                  '_geosite_cn': '/data/rules/cn.txt',
                },
              )['rules']
              as List<dynamic>;

      // A list this app downloaded is a rule provider, and corduit 0.4.0 names
      // those with `RULE-SET`. `GEOSITE` would be read as a category in a
      // geosite database the build does not carry, so the reference is
      // rewritten while its position and target stay put.
      expect(rules[0], {
        'rule_type': 'rule_set',
        'payload': '_geosite_cn',
        'outbound': 'DIRECT',
        'process_name': null,
      });
      // The second category has no provider, so it is skipped loudly rather
      // than left in place as a rule that can never fire.
      expect(
        rules.where((rule) => (rule as Map)['rule_type'] == 'rule_set'),
        hasLength(1),
      );
      expect(warnings.join('\n'), contains('geolocation-!cn'));
    },
  );

  test('a mode guard becomes a proxy-mode rule', () {
    const yaml = '''
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - DOMAIN-SUFFIX,example.com,DIRECT
  - PROXY-MODE,global,PROXY
  - MATCH,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    expect(rules[1], {
      'rule_type': 'proxy_mode',
      'payload': 'global',
      'outbound': 'PROXY',
      'process_name': null,
    });
  });

  test('a mode guard is normalised to the engine spelling', () {
    // The engine parses the payload against an exact vocabulary when it
    // compiles the rules, so `Global` has to become `global` here or the whole
    // profile is refused at start-up.
    const yaml = '''
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - PROXY-MODE,Global,PROXY
  - MATCH,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    expect((rules.first as Map)['payload'], 'global');
  });

  test('a mode guard on a mode the engine lacks stops a strict conversion', () {
    expect(
      () => ConfigConverter.convertClashYamlToJson(
        'rules:\n  - PROXY-MODE,turbo,DIRECT\n  - MATCH,DIRECT',
        requireCompleteRules: true,
      ),
      throwsA(predicate((error) => error.toString().contains('turbo'))),
    );
  });

  test('a nested mode guard is read like any other condition', () {
    const yaml = '''
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - AND,((PROXY-MODE,Global),(DOMAIN-SUFFIX,example.com)),PROXY
  - MATCH,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;
    final guard = rules.first as Map;

    expect(guard['rule_type'], 'and');
    expect(guard['rules'], [
      {
        'type': 'proxy_mode',
        'payload': 'global',
        'process_name': null,
        'outbound': 'PROXY',
      },
      {
        'type': 'domain_suffix',
        'payload': 'example.com',
        'process_name': null,
        'outbound': 'PROXY',
      },
    ]);
  });

  test('inbound rules carry their payload and target through', () {
    const yaml = '''
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - IN-PORT,7897,PROXY
  - IN-TYPE,SOCKS5,PROXY
  - IN-USER,alice,PROXY
  - IN-NAME,mixed,PROXY
  - MATCH,DIRECT
''';

    final rules = convert(yaml)['rules'] as List<dynamic>;

    // The engine matches these case-insensitively and against the inbound's
    // own identity, so the payload travels as written and the target is the
    // group the profile named.
    final expected = [
      ('in_port', '7897'),
      ('in_type', 'SOCKS5'),
      ('in_user', 'alice'),
      ('in_name', 'mixed'),
    ];
    for (final (index, predicate) in expected.indexed) {
      final rule = rules[index];
      expect(rule['rule_type'], 'and');
      expect(rule['outbound'], 'PROXY');
      expect(rule['rules'].single, {
        'type': predicate.$1,
        'payload': predicate.$2,
        'outbound': 'PROXY',
      });
    }
  });

  test('logical rules become nested conditions instead of being dropped', () {
    const yaml = '''
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - AND,((DOMAIN-SUFFIX,google.com),(NETWORK,tcp)),PROXY
  - OR,((DST-PORT,80,443),(NOT,((DOMAIN-KEYWORD,ads)))),PROXY
  - MATCH,DIRECT
''';

    final warnings = <String>[];
    final rules =
        convert(yaml, onWarning: warnings.add)['rules'] as List<dynamic>;

    expect(warnings, isEmpty);

    // The condition keeps its bracket structure: an AND of a domain and a
    // network child, each with the type the engine knows and the target the
    // profile named.
    final logical = rules[0] as Map;
    expect(logical['rule_type'], 'and');
    expect(logical['payload'], '');
    expect(logical['outbound'], 'PROXY');
    final children = (logical['rules'] as List).cast<Map>();
    expect(children, hasLength(2));
    expect(children[0]['type'], 'domain_suffix');
    expect(children[0]['payload'], 'google.com');
    expect(children[1]['type'], 'network');
    expect(children[1]['payload'], 'tcp');
    expect(children.every((child) => child['outbound'] == 'PROXY'), isTrue);

    // A port list inside one condition stays in that condition, and a nested
    // NOT is converted in place.
    final or = rules[1] as Map;
    expect(or['rule_type'], 'or');
    final orChildren = (or['rules'] as List).cast<Map>();
    expect(orChildren[0]['type'], 'dst_port');
    expect(orChildren[0]['payload'], '80,443');
    final negated = orChildren[1];
    expect(negated['type'], 'not');
    expect((negated['rules'] as List).single['payload'], 'ads');
  });

  test(
    'a logical rule with an unreadable condition is skipped, not half-kept',
    () {
      const yaml = '''
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - AND,((DOMAIN-SUFFIX,google.com),(UNSUPPORTED,whatever)),PROXY
  - AND,((DOMAIN-SUFFIX,google.com),(NETWORK,tcp),PROXY
  - NOT,((DOMAIN-SUFFIX,a.com),(DOMAIN-SUFFIX,b.com)),PROXY
  - MATCH,DIRECT
''';

      final warnings = <String>[];
      final rules =
          convert(yaml, onWarning: warnings.add)['rules'] as List<dynamic>;

      // Only the catch-all survives: a condition with an unknown sub-rule, one
      // whose brackets do not close, and a NOT over two conditions would all
      // match traffic the profile meant to protect.
      expect(rules, hasLength(1));
      expect((rules.single as Map)['rule_type'], 'match');
      expect(warnings, hasLength(3));
    },
  );

  test('nesting past the engine limit is refused, not walked', () {
    // Nine nested AND conditions: the engine compiles at most eight, so the
    // converter stops on the same line instead of recursing through a
    // profile-written recursion.
    var condition = '(DOMAIN-SUFFIX,a.com)';
    for (var i = 0; i < 9; i++) {
      condition = '((AND,$condition))';
    }
    final yaml =
        '''
proxies: []
proxy-groups:
  - name: PROXY
    type: select
    proxies: [DIRECT]
rules:
  - AND,$condition,PROXY
  - MATCH,DIRECT
''';

    final warnings = <String>[];
    final rules =
        convert(yaml, onWarning: warnings.add)['rules'] as List<dynamic>;

    expect(rules, hasLength(1));
    expect((rules.single as Map)['rule_type'], 'match');
    expect(warnings, hasLength(1));
  });
}
