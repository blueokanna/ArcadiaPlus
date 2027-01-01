import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/custom_node.dart';
import 'package:arcadiaplus/src/services/mihomo_groups.dart';
import 'package:arcadiaplus/src/services/profile_download.dart';
import 'package:arcadiaplus/src/services/profile_qr.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:arcadiaplus/src/services/profile_yaml.dart';
import 'package:arcadiaplus/src/services/proxy_provider_service.dart';
import 'package:arcadiaplus/src/services/rule_provider_service.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/proxy_engine_fake.dart' show ReadyNativeEngine;
import 'support/route_probe.dart';

class _Loopback extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

const _dynamic = '''
base: &node {type: socks5, server: edge.example, port: 1080}
proxies:
  - {<<: *node, name: HK2}
  - {<<: *node, name: HK1}
  - {<<: *node, name: US}
proxy-providers:
  West:
    type: inline
    override: {additional-prefix: 'P-'}
    payload:
      - {<<: *node, name: hk3}
      - {<<: *node, name: HK4, type: http}
      - {<<: *node, name: HK-old}
      - {<<: *node, name: US}
proxy-groups:
  - name: Pool
    type: select
    proxies: [DIRECT]
    include-all: true
    filter: '(?i)hk'
    exclude-filter: 'old'
    exclude-type: HTTP
  - {name: East, type: select, use: [West], filter: 'US`hk'}
  - {name: Closed, type: select, include-all-proxies: true, filter: 'empty', empty-fallback: REJECT}
rules: ['MATCH,Pool']
''';

const _sing = '''{
  "outbounds": [
    {"type":"selector","tag":"Pool","outbounds":["bypass","edge"],"default":"edge"},
    {"type":"direct","tag":"bypass"},
    {"type":"socks","tag":"edge","server":"edge.example","server_port":1080}
  ],
  "route":{"rules":[{"domain_suffix":["example.org"],"outbound":"bypass"}],"final":"Pool"}
}''';

const _surge = '''[Proxy]
edge = socks5, edge.example, 1080
[Proxy Group]
Pool = select, edge, DIRECT
[Rule]
DOMAIN-SUFFIX,example.org,DIRECT
FINAL,Pool
''';

Map<String, dynamic> _groupOptions(String source, String group) {
  final config = ConfigConverter.convertClashYaml(
    source,
    requireCompleteRules: true,
  );
  final node = (config['outbounds'] as List).singleWhere(
    (e) => e['tag'] == group,
  );
  return jsonDecode(node['options']) as Map<String, dynamic>;
}

List<String> _members(String source, String group) =>
    (_groupOptions(source, group)['outbounds'] as List).cast<String>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  if (native.isNotEmpty) {
    setUpAll(
      () async => RustLib.init(
        externalLibrary: ExternalLibrary.open(File(native).absolute.path),
      ),
    );
    tearDownAll(RustLib.dispose);
  }
  Future<void> check(String source) async {
    expect(SubscriptionContent.prepare(source), source);
    final config = ConfigConverter.convertClashYaml(
      source,
      requireCompleteRules: true,
    );
    if (native.isNotEmpty) {
      expect(await core.testConfig(configJson: jsonEncode(config)), isTrue);
    }
  }

  test('numeric Mihomo credentials follow the YAML value on every path', () async {
    // Values observed on the wire from Mihomo v1.19.36 against a local HTTP proxy.
    const passwords = {
      '123456': '123456',
      '01234': '668',
      '00099': '9.9E+01',
      '000010': '8',
      '0x1F': '31',
      '1e4': '1E+04',
      '"000010"': '000010',
      '0b101': '5',
      '0o123': '83',
      '01_234': '668',
      '1_2e1': '1.2E+02',
      '0xffffffffffffffff': '18446744073709551615',
      '18446744073709551615': '18446744073709551615',
      '18446744073709551616': '1.8446744073709552E+19',
      '01777777777777777777777': '18446744073709551615',
      '-0123': '-83',
      '-0x1F': '-31',
      '+0b11': '3',
      '0.01': '1E-02',
      '-0.0': '-0E+00',
      '1e309': '1e309',
      '0bnot': '0bnot',
      '"0b101"': '0b101',
      "'01_234'": '01_234',
      '!!str 01_234': '01_234',
      '&pin 01_234': '668',
      '*pin': '668',
    };
    final nodes = [
      for (final (i, password) in passwords.keys.indexed)
        '  - {name: node$i, type: http, server: edge.example, port: 8080, username: ${1000 + i}, password: $password}',
    ].join('\n');
    final source = "proxies:\n$nodes\nrules: ['MATCH,node0']\n";
    await check(source);
    for (final profile in [
      source,
      SubscriptionContent.prepare(nodes),
      SubscriptionContent.customNodes(nodes, 'local'),
    ]) {
      final preview = ConfigConverter.parseClashConfig(profile).proxies;
      expect(preview.map((p) => p.options['password']), passwords.values);
      final config = ConfigConverter.convertClashYaml(
        profile,
        requireCompleteRules: true,
      );
      final http = (config['outbounds'] as List).where(
        (e) => e['outbound_type'] == 'http',
      );
      expect(
        http.map((e) => jsonDecode(e['options'])['password']),
        passwords.values,
      );
      expect(jsonDecode(http.first['options'])['username'], '1000');
    }
    const provider = '''login: &login {username: 1000, password: 01234}
proxy-providers:
  a:
    type: inline
    payload: [{<<: *login, name: edge, type: http, server: edge.example, port: 8080}]
proxy-groups: [{name: Pool, type: select, use: [a]}]
rules: ['MATCH,Pool']''';
    await check(provider);
    expect(
      ConfigConverter.parseClashConfig(provider)
          .proxies
          .single
          .options['password'],
      '668',
    );
    for (final bad in ['true', 'false', '.nan', '.inf', '1' * 257]) {
      expect(
        () => SubscriptionContent.prepare(provider.replaceFirst('01234', bad)),
        throwsFormatException,
      );
    }
    expect(
      () => SubscriptionContent.prepare(
        _sing.replaceFirst(
          '"server_port":1080',
          '"server_port":1080,"username":1000,"password":123456',
        ),
      ),
      throwsFormatException,
    );
  });

  test(
    'manual edits preserve credentials and refuse to replace custom routing',
    () async {
      final text = SubscriptionContent.customNodes('''
    - {name: A, type: socks5, server: edge.example, port: 1080, username: user, password: "a#b:c"}
    - {name: B, type: http, server: edge.example, port: 3128}
    ''', 'manual');
      final nodes = ManualNodes.read(text);
      final reversed = ManualNodes.compose(nodes.reversed.toList());
      expect(_members(reversed, 'Proxy'), ['B', 'A']);
      expect(ManualNodes.read(reversed).last.options, nodes.first.options);
      final edited = ManualNodes.fromInput(
        SubscriptionContent.customNodes(nodes.first.options, 'New'),
      );
      expect(edited.single.name, 'New');
      final next = ManualNodes.compose(edited);
      expect(_members(next, 'Proxy'), ['New']);
      await check(next);
      expect(
        () =>
            ManualNodes.read(text.replaceFirst('MATCH,Proxy', 'MATCH,DIRECT')),
        throwsFormatException,
      );
    },
  );

  test('named direct and reject actions keep their labels and stay out of automatic GLOBAL', () async {
    const source = '''proxies:
  - {name: Bypass, type: direct}
  - {name: Block, type: reject}
  - {name: Exit, type: socks5, server: edge.example, port: 1080}
proxy-groups:
  - {name: Pool, type: select, proxies: [Exit, Bypass, Block]}
  - {name: Automatic, type: select, include-all: true, exclude-type: 'direct|reject'}
rules: ['DOMAIN,local.example,Bypass', 'DOMAIN,deny.example,Block', 'MATCH,Pool']''';
    await check(source);
    expect(_members(source, 'Pool'), ['Exit', 'Bypass', 'Block']);
    for (final name in ['GLOBAL', 'Automatic']) {
      expect(_members(source, name), ['Exit']);
    }
    final config = ConfigConverter.convertClashYaml(
      source,
      requireCompleteRules: true,
    );
    expect((config['rules'] as List).map((r) => r['outbound']), [
      'Bypass',
      'Block',
      'Pool',
    ]);
    final nodes = ConfigConverter.parseProxyConfig(source).proxies;
    expect(nodes.where((p) => p.supportsHttpProbe).map((p) => p.name), [
      'Exit',
    ]);
    for (final extra in [
      'interface-name: eth1',
      'routing-mark: 9',
      'server: edge.example',
    ]) {
      expect(
        () => SubscriptionContent.prepare(
          source.replaceFirst('type: direct', 'type: direct, $extra'),
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'Surge policy aliases preserve group choices and routing targets',
    () async {
      const source = '''[Proxy]
On = direct
Off = reject
DIRECT = reject
edge = socks5, edge.example, 1080
[Proxy Group]
Pool = select, edge, On, Off, DIRECT, icon-url=https://example.org/icon.png
[Rule]
DOMAIN,local.example,On
DOMAIN,deny.example,Off
FINAL,Pool''';
      await check(source);
      expect(_members(source, 'Pool'), ['edge', 'On', 'Off', 'DIRECT']);
      expect(_members(source, 'GLOBAL'), ['edge']);
      final parsed = ConfigConverter.parseProxyConfig(source);
      expect(parsed.proxyGroups.first.icon, 'https://example.org/icon.png');
      expect(parsed.proxies.map((node) => node.engineType), [
        'direct',
        'reject',
        'socks5',
      ]);
      for (final extra in [
        'direct, interface=utun0',
        'reject-drop',
        'reject, interface=en1',
      ]) {
        expect(
          () => SubscriptionContent.prepare(
            source.replaceFirst('On = direct', 'On = $extra'),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => SubscriptionContent.prepare(
          source.replaceFirst('DIRECT = reject', 'CELLULAR = reject'),
        ),
        throwsFormatException,
      );
    },
  );

  test('Mihomo merges, source order, filters and explicit fallback reach the engine', () async {
    await check(_dynamic);
    expect(_members(_dynamic, 'Pool'), ['DIRECT', 'HK1', 'HK2', 'P-hk3']);
    expect(_members(_dynamic, 'East'), ['P-US', 'P-hk3']);
    expect(_members(_dynamic, 'Closed'), ['REJECT']);
    for (final bad in [
      'use: [missing]',
      'include-all-proxies: true, filter: missing',
      'include-all: true, filter: "["',
      'proxies: [absent], exclude-filter: absent, empty-fallback: DIRECT',
    ]) {
      expect(
        () => SubscriptionContent.prepare(
          'proxy-groups: [{name: Group, type: select, $bad}]',
        ),
        throwsFormatException,
      );
    }
  });
  test('Mihomo preserves repeated sources and applies global sorting only for multiple filters', () async {
    const source = '''
proxies: [{name: HK-local, type: http, server: local.example, port: 8080}]
proxy-providers:
  west:
    type: inline
    health-check: {enable: false, url: https://first.example/test, timeout: 700, interval: 8}
    payload:
      - {name: US, type: http, server: us.example, port: 8080}
      - {name: HK, type: http, server: hk.example, port: 8080}
  east:
    type: inline
    health-check: {enable: true, url: https://second.example/test, timeout: '1300', interval: '120'}
    payload: [{name: JP, type: http, server: jp.example, port: 8080}]
proxy-groups:
  - {name: Weighted, type: load-balance, strategy: round-robin, use: [west, east, west]}
  - {name: Local, type: select, include-all-proxies: true, filter: 'HK`local'}
  - {name: Combined, type: select, proxies: [REJECT], use: [west, east, west], filter: 'HK`US|JP'}
  - {name: Automatic, type: url-test, use: [east]}
  - {name: Disabled, type: select, use: [west]}
rules: ['MATCH,Weighted']
''';
    await check(source);
    expect(_members(source, 'Weighted'), ['US', 'HK', 'JP', 'US', 'HK']);
    expect(_members(source, 'Local'), ['HK-local', 'HK-local']);
    expect(_members(source, 'Combined'), ['HK', 'US', 'JP', 'REJECT']);
    final weighted = _groupOptions(source, 'Weighted');
    expect(weighted['url'], 'https://first.example/test');
    expect(weighted.containsKey('timeout'), false);
    final disabled = _groupOptions(source, 'Disabled');
    expect(disabled['url'], weighted['url']);
    expect(disabled.containsKey('interval'), false);
    expect(disabled.containsKey('timeout'), false);
    final automatic = _groupOptions(source, 'Automatic');
    expect(automatic['interval'], 120);
    expect(automatic['timeout'], 1300);
    for (final option in ['timeout: 60001', 'interval: -1', 'lazy: 3']) {
      expect(
        () => SubscriptionContent.prepare(
          source
              .replaceFirst('timeout: 700', option)
              .replaceFirst(', interval: 8', ''),
        ),
        throwsFormatException,
      );
    }
    expect(
      () => SubscriptionContent.prepare(
        source.replaceFirst(
          'enable: true',
          'enable: true, expected-status: 204',
        ),
      ),
      throwsA(isA<UnsupportedProbeStatus>()),
    );
  });

  test(
    'Mihomo includes local names and provider names in UTF-8 order',
    () async {
      const text =
          '''base: &node {type: socks5, server: edge.example, port: 1080}
proxies:
  - {<<: *node, name: '🌎'}
  - {<<: *node, name: 'Ａ'}
proxy-providers:
  '🌐': {type: inline, payload: [{<<: *node, name: second}]}
  'Ｚ': {type: inline, payload: [{<<: *node, name: first}]}
proxy-groups: [{name: Pool, type: select, include-all: true}]
rules: ['MATCH,Pool']''';
      await check(text);
      expect(_members(text, 'Pool'), ['Ａ', '🌎', 'first', 'second']);
    },
  );

  test('probe status ranges preserve Corduit success semantics and give a safe import error', () async {
    String withOption(String option) =>
        '''proxy-groups:
  - {name: Automatic, type: url-test, proxies: [DIRECT, REJECT], $option}
rules: ['MATCH,Automatic']''';
    for (final status in [
      '200-399',
      '300-399/200-299',
      '200-350/320-398/399',
    ]) {
      await check(withOption("expected-status: '$status'"));
    }
    for (final status in [
      '204',
      '*',
      '200-299/301-399',
      '199-399',
      '200-400',
    ]) {
      expect(
        () => SubscriptionContent.prepare(
          withOption("expected-status: '$status'"),
        ),
        throwsA(isA<UnsupportedProbeStatus>()),
      );
    }
    for (final setting in [
      'expected-status: 300-200',
      'expected-status: 200//204',
      'expected-status: true',
      'max-failed-times: -1',
      'lazy: 3',
    ]) {
      expect(
        () => SubscriptionContent.prepare(withOption(setting)),
        throwsFormatException,
      );
    }
    SharedPreferences.setMockInitialValues({});
    final provider = ProfilesProvider();
    addTearDown(provider.dispose);
    await provider.loadProfiles();
    expect(
      await provider.addProfileFromFile(
        'status',
        'file',
        withOption('expected-status: 204'),
      ),
      false,
    );
    expect(provider.importIssue, ImportIssue.probeStatus);
    expect(provider.profiles, isEmpty);
  });

  test(
    'Mihomo group defaults and explicit strategies survive conversion',
    () async {
      const source = '''proxy-groups:
  - {name: Latency, type: url-test, proxies: [DIRECT, REJECT], interval: 0, timeout: "4000"}
  - {name: Pool, type: load-balance, proxies: [DIRECT, REJECT]}
  - {name: Failover, type: fallback, passive: true, proxies: [DIRECT, REJECT]}
rules: ['MATCH,Pool']''';
      await check(source);
      final latency = _groupOptions(source, 'Latency');
      expect(latency['url'], 'https://www.gstatic.com/generate_204');
      expect(latency['timeout'], 4000);
      expect(latency['tolerance'], 0);
      expect(latency['interval'], 300);
      expect(_groupOptions(source, 'Failover')['passive'], true);
      expect(_groupOptions(source, 'Pool')['strategy'], 'consistent-hashing');
      String add(String setting) =>
          source.replaceFirst('load-balance,', 'load-balance, $setting,');
      final warnings = <String>[];
      ConfigConverter.convertClashYaml(
        add('lazy: false, max-failed-times: 2'),
        requireCompleteRules: true,
        onWarning: warnings.add,
      );
      expect(warnings.join(' '), contains('lazy'));
      expect(warnings.join(' '), contains('max-failed-times'));
      await check(
        add(
          'strategy: smart, urls: [https://one.example/, https://two.example/]',
        ),
      );
      for (final strategy in [
        'round-robin',
        'sticky-sessions',
        'consistent-hashing',
      ]) {
        expect(
          _groupOptions(add('strategy: $strategy'), 'Pool')['strategy'],
          strategy,
        );
      }
      for (final invalid in [
        add('strategy: unknown'),
        add('strategy: smart, urls: []'),
        add('strategy: smart, urls: [file:///invalid]'),
        add('hash-key: in-user'),
        add('interval: -1'),
        add('passive: true'),
        source.replaceFirst('interval: 0', 'tolerance: 65536'),
      ]) {
        expect(
          () => SubscriptionContent.prepare(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'sing-box and Surge keep independent probe and persistence defaults',
    () async {
      final sing = _sing
          .replaceFirst('"selector"', '"urltest"')
          .replaceFirst(',"default":"edge"', '');
      for (final text in [
        sing,
        sing.replaceFirst(
          '"urltest"',
          '"urltest", "interval":"0s", "tolerance":0',
        ),
      ]) {
        await check(text);
        final options = _groupOptions(text, 'Pool');
        expect(options['interval'], 180);
        expect(options['tolerance'], 50);
        expect(options['url'], 'https://www.gstatic.com/generate_204');
      }
      for (final persistent in [null, false, true]) {
        final option = persistent == null ? '' : ', persistent=$persistent';
        final text = _surge.replaceFirst(
          'select, edge, DIRECT',
          'load-balance, edge, DIRECT$option',
        );
        await check(text);
        final options = _groupOptions(text, 'Pool');
        expect(options['interval'], 600);
        expect(
          options['strategy'],
          persistent == true ? 'consistent-hashing' : 'round-robin',
        );
      }
      expect(
        () => SubscriptionContent.prepare(
          _surge.replaceFirst('edge, DIRECT', 'edge, DIRECT, persistent=true'),
        ),
        throwsFormatException,
      );
    },
  );

  test('Mihomo budgets adjacent repetitions without rejecting ordinary name filters', () {
    String filter(String expression) =>
        _dynamic.replaceFirst('(?i)hk', expression);
    for (final expression in [
      r'(?i)^(?!.*old).*(?:hk|jp)\d{1,3}$',
      r'(?i)^(?:P-)?hk\p{Number}+$',
      r'(?i)^(?:.*hk[0-9]|.*jp[0-9]|.*tw[0-9])$',
    ]) {
      expect(_members(filter(expression), 'Pool'), [
        'DIRECT',
        'HK1',
        'HK2',
        'P-hk3',
      ]);
    }
    for (final expression in [
      'a*a*a*a*X',
      'a{0,512}a{0,512}a{0,512}X',
      'a{9999999}',
      '${'a?' * 24}X',
      '${'(a|aa)' * 20}X',
    ]) {
      expect(
        () => SubscriptionContent.prepare(filter(expression)),
        throwsFormatException,
      );
    }
    final expensive = filter('.*a.*b').replaceFirst('HK1', 'a' * 512);
    expect(() => SubscriptionContent.prepare(expensive), throwsFormatException);
    expect(
      () => SubscriptionContent.prepare(
        _dynamic.replaceFirst(
          "additional-prefix: 'P-'",
          "proxy-name: [{pattern: 'a*a*a*a*X', target: 'x'}]",
        ),
      ),
      throwsFormatException,
    );
  });
  if (native.isNotEmpty) {
    for (final format in ['Mihomo', 'sing-box', 'Surge']) {
      test(
        '$format routes through the default selector and keeps explicit rules after a switch',
        () => HttpOverrides.runWithHttpOverrides(() async {
          final peer = await RouteProbe.bind();
          final source = switch (format) {
            'Mihomo' =>
              '''# 提供器
base: &base {type: http, server: 127.0.0.1}
proxy-providers:
  local:
    type: inline
    override: {additional-prefix: Route}
    payload:
      - {<<: *base, name: B, port: ${peer.secondPort}}
      - {<<: *base, name: A, port: ${peer.firstPort}}
proxy-groups:
  - {name: Pool, type: select, use: [local]}
rules: ['DOMAIN,first.invalid,RouteA', 'DOMAIN,second.invalid,RouteB', 'MATCH,Pool']
''',
            'sing-box' =>
              '''// 默认节点排在列表的第二位
{
  "outbounds": [
    {"type":"selector","tag":"Pool","outbounds":["RouteA","RouteB"],"default":"RouteB"},
    {"type":"http","tag":"RouteA","server":"127.0.0.1","server_port":${peer.firstPort}},
    {"type":"http","tag":"RouteB","server":"127.0.0.1","server_port":${peer.secondPort}}
  ],
  "route":{"rules":[
    {"domain":"first.invalid","outbound":"RouteA"},
    {"domain":"second.invalid","outbound":"RouteB"}
  ],"final":"Pool"}
}
''',
            _ =>
              '''# 策略组
[Proxy]
RouteA = http, 127.0.0.1, ${peer.firstPort}
RouteB = http, 127.0.0.1, ${peer.secondPort}
[Proxy Group]
Pool = select, RouteB, RouteA
[Rule]
DOMAIN,first.invalid,RouteA
DOMAIN,second.invalid,RouteB
FINAL,Pool
''',
          };
          final crlf = source.replaceAll('\n', '\r\n');
          final prepared = SubscriptionContent.prepare(crlf);
          expect(prepared, crlf);
          final wire = ConfigConverter.convertClashYamlToJson(
            prepared,
            generalSettings: GeneralSettings(
              mixedPort: peer.port,
              socksPort: 0,
              httpPort: 0,
            ),
            dnsSettings: DnsSettings(overrideDns: true, enable: false),
            requireCompleteRules: true,
          );
          // Corduit keeps manual choices by group tag across engine restarts.
          // Exercise the app's profile-scoped restore before opening listeners.
          const engine = ReadyNativeEngine();
          SharedPreferences.setMockInitialValues({
            ProfileSelections.key('previous', 'Pool'): 'RouteA',
          });
          await core.initializeCorduit(configJson: wire);
          try {
            await ProfileSelections.restore('previous', engine);
            expect(await engine.selected('Pool'), 'RouteA');
            await ProfileSelections.restore(format, engine);
            expect(await engine.selected('Pool'), 'RouteB');
            await core.startCorduit();
            expect(await peer.via('first.invalid', 443), 'first');
            expect(await peer.via('fallback.invalid', 443), 'second');
            expect(await engine.select('Pool', 'RouteA'), isTrue);
            expect(await peer.via('fallback.invalid', 443), 'first');
            expect(await peer.via('second.invalid', 443), 'second');
          } finally {
            await core.stopCorduit();
          }
        }, _Loopback()),
      );
    }
    test(
      'Corduit sends both inner CONNECT requests through the dialer socket',
      () => HttpOverrides.runWithHttpOverrides(() async {
        final peer = await RouteProbe.bind();
        final source =
            '''mixed-port: ${peer.port}
bind-address: 127.0.0.1
dns: {enable: false}
proxies:
  - {name: exit, type: http, server: exit.invalid, port: 3128, dialer-proxy: middle}
  - {name: middle, type: http, server: middle.invalid, port: 8000, dialer-proxy: entry}
  - {name: entry, type: http, server: 127.0.0.1, port: ${peer.firstPort}}
rules: ['MATCH,GLOBAL']
''';
        await core.initializeCorduit(
          configJson: ConfigConverter.convertClashYamlToJson(
            source,
            requireCompleteRules: true,
          ),
        );
        try {
          await core.startCorduit();
          expect(
            await peer.via(
              'target.invalid',
              443,
              hops: ['middle.invalid:8000', 'exit.invalid:3128'],
            ),
            'first',
          );
          expect(
            await core.selectProxyInGroup(
              groupName: 'GLOBAL',
              proxyName: 'middle',
            ),
            isTrue,
          );
          expect(
            await peer.via(
              'target.invalid',
              443,
              hops: ['middle.invalid:8000'],
            ),
            'first',
          );
        } finally {
          await core.stopCorduit();
        }
      }, _Loopback()),
    );
  }

  test(
    'Mihomo provider filtering precedes ordered renames and dialer overrides',
    () async {
      const source = r'''proxies:
  - {name: bridge, type: socks5, server: front.example, port: 1080}
proxy-providers:
  origin:
    type: inline
    filter: 'US`(?i)hk`US'
    exclude-filter: retired
    dialer-proxy: bridge
    health-check: {enable: true, url: https://probe.example/204, timeout: 2200, interval: 125}
    override:
      proxy-name:
        - {pattern: '(?i)^(hk|us)-(\d+)$', target: '$2-$1'}
        - {pattern: '^0', target: ''}
      additional-prefix: '['
      additional-suffix: ']'
    payload:
      - {name: hk-03, type: socks5, server: hk.example, port: 1080}
      - {name: US-02, type: http, server: us.example, port: 8080}
      - {name: US-retired, type: socks5, server: retired.example, port: 1080}
      - {name: US-02, type: http, server: other.example, port: 8080}
proxy-groups:
  - {name: Pool, type: url-test, use: [origin]}
  - {name: Custom, type: select, use: [origin], timeout: 3500, url: https://custom.example/204}
rules: ['MATCH,Pool']
''';
      await check(source);
      expect(_members(source, 'Pool'), ['[2-US]', '[3-hk]']);
      expect(_members(source, '[2-US]').first, 'bridge');
      final parsed = ConfigConverter.parseProxyConfig(source);
      expect(parsed.proxies[1].server, 'us.example');
      expect(parsed.proxyGroups.first.url, 'https://probe.example/204');
      expect(parsed.proxyGroups.first.timeoutMs, 2200);
      expect(parsed.proxyGroups.first.interval, 125);
      expect(parsed.proxyGroups[1].url, 'https://custom.example/204');
      expect(parsed.proxyGroups[1].timeoutMs, 3500);
      for (final invalid in [
        source.replaceFirst('US`(?i)hk`US', '(a|aa)+'),
        source.replaceFirst('US`(?i)hk`US', '((a+))+'),
        source.replaceFirst(r'$2-$1', 'identical'),
        source.replaceFirst('timeout: 2200', 'timeout: -1'),
        _dynamic.replaceFirst('empty-fallback: REJECT', 'empty-fallback: Pool'),
      ]) {
        expect(
          () => SubscriptionContent.prepare(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test('scheduled refresh requests only due lists and retains the other payloads', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final source =
          '''proxy-providers:
  west: {type: http, url: $base/a, interval: 60}
  east: {type: http, url: $base/b, interval: 3600}
  static: {type: http, url: $base/c}
proxy-groups: [{name: Pool, type: select, use: [west,east,static]}]
rules: ['MATCH,Pool']
''';
      final requests = <String>[];
      var revision = 1;
      server.listen((req) async {
        final name = req.uri.pathSegments.single;
        requests.add(name);
        req.response.write(
          'proxies: [{name: $name$revision, type: http, server: edge.example, port: 3128}]',
        );
        await req.response.close();
      });
      final original = await ProxyProviderService.resolve(source);
      expect(requests, ['a', 'b', 'c']);
      expect(original.refreshAt.last, 0);
      expect(original.refreshAt[1] - original.refreshAt.first, 3540000);
      revision++;
      final updated = await ProxyProviderService.resolve(
        source,
        previous: (
          snapshot: original.snapshot!,
          refreshAt: [1, original.refreshAt[1], 0],
        ),
      );
      expect(requests, ['a', 'b', 'c', 'a']);
      expect(updated.refreshAt[1], original.refreshAt[1]);
      expect(_members(updated.snapshot!, 'Pool'), ['a2', 'b1', 'c1']);
      await check(updated.snapshot!);
    }, _Loopback());
  });

  test('sing-box timers, UDP transports and explicit TLS fields survive native validation', () async {
    const source = '''{
      "outbounds": [
        {"type":"socks", "tag":"First", "server":"edge.example", "server_port":1080,
         "network":["tcp","udp"], "udp_over_tcp":{"enabled":true,"version":1}},
        {"type":"shadowsocks", "tag":"Second", "server":"ss.example", "server_port":443,
         "method":"aes-128-gcm", "password":"example", "udp_over_tcp":true},
        {"type":"anytls", "tag":"Third", "server":"any.example", "server_port":443,
         "password":"example", "idle_session_check_interval":"15000ms", "idle_session_timeout":"1m5s",
         "min_idle_session":2, "tls":{"enabled":true,"utls":{"enabled":false},"insecure":true}},
        {"type":"tuic", "tag":"Last", "server":"quic.example", "server_port":443,
         "uuid":"00112233-4455-4677-8899-aabbccddeeff", "password":"example", "heartbeat":"1.25s",
         "udp_over_stream":false,"zero_rtt_handshake":false,
         "tls":{"enabled":true,"disable_sni":true,"alpn":["h3"]}}
      ], "route":{"final":"First"}
    }''';
    await check(source);
    final nodes = ConfigConverter.parseClashConfig(source).proxies;
    expect(nodes[0].options['udp-over-tcp-version'], 1);
    expect(nodes[1].options['udp-over-tcp'], true);
    expect(nodes[2].options['idle-session-check-interval'], 15);
    expect(nodes[2].options['idle-session-timeout'], 65);
    expect(nodes[2].options['min-idle-session'], 2);
    expect(nodes[2].options['skip-cert-verify'], true);
    expect(nodes[3].options['heartbeat-interval'], 1250);
    expect(nodes[3].options['disable-sni'], true);
    for (final bad in [
      source.replaceFirst('15000ms', '15001ms'),
      source.replaceFirst('1.25s', '99ms'),
      source.replaceFirst('"version":1', '"version":3'),
      source.replaceFirst('["tcp","udp"]', '["udp"]'),
      source.replaceFirst(
        '"zero_rtt_handshake":false',
        '"zero_rtt_handshake":true',
      ),
    ]) {
      expect(() => SubscriptionContent.prepare(bad), throwsFormatException);
    }
  });

  test(
    'Surge distinguishes TUIC identities, TLS names and obfuscation settings',
    () async {
      const source = '''[Proxy]
V4 = tuic, old.example, 443, token=demo, alpn=h3
V5 = tuic-v5, quic.example, 443, uuid=00112233-4455-4677-8899-aabbccddeeff, password=demo, sni=off, alpn=h3
Quic = hysteria2, h.example, 443, password=demo, download-bandwidth=240, salamander-password="ab,cd", skip-cert-verify=true
Edge = ss, e.example, 8443, encrypt-method=aes-128-gcm, password=demo, obfs=http, obfs-host=www.example, obfs-uri=/path
Secure = anytls, a.example, 443, password=demo, sni=secure.example, alpn="h2,http/1.1"
[Proxy Group]
Pool = select, V4, V5, Quic, Edge, Secure
[Rule]
FINAL,Pool
''';
      await check(source);
      final nodes = ConfigConverter.parseClashConfig(source).proxies;
      expect(nodes[0].options['token'], 'demo');
      expect(nodes[1].options['version'], 5);
      expect(nodes[1].options['disable-sni'], true);
      expect(nodes[2].options['obfs-password'], 'ab,cd');
      expect(nodes[2].options['skip-cert-verify'], true);
      expect(nodes[2].options['down'], 240);
      expect(nodes[3].options['plugin-opts']['uri'], '/path');
      expect(nodes[3].options['udp'], false);
      expect(nodes[4].options['alpn'], ['h2', 'http/1.1']);
      expect(SubscriptionContent.prepareForImport(source).unverifiedNodes, 1);
      for (final bad in [
        source.replaceFirst('tuic,', 'tuic-v5,'),
        source.replaceFirst('obfs=http', 'obfs=tls'),
        source.replaceFirst('secure.example', 'off'),
      ]) {
        expect(() => SubscriptionContent.prepare(bad), throwsFormatException);
      }
    },
  );

  test('Surge preserves VLESS transports and VMess AEAD cipher choices', () async {
    const id = '186d9288-78d7-48a7-9415-49aca63c5cc6';
    const vless = 'vless, edge.example, 443, username=$id';
    const aead = 'vmess, edge.example, 443, username=$id, vmess-aead=true';
    const source =
        '''[Proxy]
Vision = $vless, flow=xtls-rprx-vision, sni=cover.example, reality-public-key=3-Dh4uPk5ebn6Onq6-zt7u_w8fLz9PX29_j5-vv8_f4, reality-short-id=0012
Socket = $vless, tls=true, ws=true, ws-path=/ws, ws-headers=Host:front.example|X-Id:a:b
Upgrade = $vless, ws=true, ws-http-upgrade=true, ws-path=/up
Rpc = $vless, tls=true, grpc=true, grpc-service-name=api, grpc-mode=multi, grpc-authority=front.example
Upload = $vless, tls=true, xhttp=true, xhttp-host=front.example, xhttp-path=/path, xhttp-mode=packet-up, xhttp-padding-bytes=128, xhttp-max-each-post-bytes=32768, xhttp-min-posts-interval=40
Stream = $vless, tls=true, xhttp=true, xhttp-mode=stream-one, xhttp-no-grpc-header=true
Default = $aead
Cipher = $aead, encrypt-method=chacha20-ietf-poly1305, ws=true, ws-http-upgrade=true
[Rule]
FINAL,Vision
''';
    await check(source);
    final nodes = ConfigConverter.parseClashConfig(source).proxies;
    expect(nodes[0].options['security'], 'reality');
    expect(nodes[0].options['short-id'], '0012');
    expect(nodes[0].options['flow'], 'xtls-rprx-vision');
    expect(nodes[1].options['ws-opts']['headers']['X-Id'], 'a:b');
    expect(nodes[2].options['httpupgrade-opts']['path'], '/up');
    expect(nodes[2].options['tls'], false);
    expect(nodes[3].options['grpc-opts'], {
      'grpc-service-name': 'api',
      'grpc-mode': 'multi',
      'authority': 'front.example',
    });
    expect(nodes[4].options['xhttp-opts'], {
      'mode': 'packet-up',
      'path': '/path',
      'host': 'front.example',
      'xPaddingBytes': 128,
      'scMaxEachPostBytes': 32768,
      'scMinPostsIntervalMs': 40,
    });
    expect(nodes[5].options['xhttp-opts']['noGRPCHeader'], true);
    expect(nodes[6].options['cipher'], 'aes-128-gcm');
    expect(nodes[6].options['alterId'], 0);
    expect(nodes[7].options['cipher'], 'chacha20-poly1305');
    for (final bad in [
      '$vless, tls=true, ws=true, grpc=true',
      '$vless, ws-http-upgrade=true',
      '$vless, ws=true, ws-headers=Host:a|host:b',
      '$vless, tls=true, xhttp=true, xhttp-headers=Host:edge.example',
      '$vless, tls=true, xhttp=true, xhttp-padding-bytes=100-1000',
      '$vless, tls=true, xhttp=true, xhttp-mode=stream-up, xhttp-min-posts-interval=10',
      '$vless, tls=true, xhttp=true, xhttp-no-grpc-header=true',
      '$vless, grpc=true',
      '$vless, flow=xtls-rprx-vision',
      'vmess, edge.example, 443, username=$id',
      'snell, edge.example, 443, psk=example',
    ]) {
      expect(
        () => SubscriptionContent.prepare(
          '[Proxy]\nEdge = $bad\n[Rule]\nFINAL,Edge',
        ),
        throwsFormatException,
      );
    }
  });

  test(
    'whole Mbps reach Corduit through providers, links and raw YAML',
    () async {
      const source = '''proxy-providers:
  A:
    type: inline
    override: {up: 2 MBps, down: 1Gbps}
    payload: [{name: Node, type: hysteria2, server: edge.example, port: 443, password: example, up: 3}]
proxy-groups: [{name: Group, type: select, use: [A]}]
rules: ['MATCH,Group']''';
      await check(source);
      final options = ConfigConverter.parseClashConfig(source)
          .proxies
          .single
          .options;
      expect(options['up'], 16);
      expect(options['down'], 1000);
      const link =
          'hy2://example@edge.example:443?up_mbps=125KBps&down=16%20Mbps#Link';
      final uri = SubscriptionContent.prepare(link);
      await check(uri);
      final node = ConfigConverter.parseClashConfig(uri).proxies.single;
      expect(node.options['up'], 1);
      expect(node.options['down'], 16);
      String yaml(String value) =>
          '''proxies:
  - {name: Node, type: hysteria2, server: edge.example, port: 443, password: example, up: "$value", down-mbps: 32}
rules: ['MATCH,Node']''';
      for (final (value, rate) in [
        ('0', 0),
        ('008', 8),
        ('125000Bps', 1),
        ('2000Kbps', 2),
        ('1TBps', 8000000),
        ('4294967295000000bps', 4294967295),
      ]) {
        final values = ConfigConverter.parseClashConfig(yaml(value))
            .proxies
            .single
            .options;
        expect(values['up'], rate);
        expect(values['down'], 32);
      }
      for (final value in [
        '1Kbps',
        '1000001bps',
        '1.5Mbps',
        '4294967296',
        '9999999999999999TBps',
        '-1',
        '1mbps',
      ]) {
        expect(
          () => SubscriptionContent.prepare(yaml(value)),
          throwsFormatException,
        );
      }
      expect(
        () => SubscriptionContent.prepare(
          link.replaceFirst('up_mbps=', 'up=2&up_mbps='),
        ),
        throwsFormatException,
      );
    },
  );

  test('Surge uses the test deadline independently of group scoring', () async {
    final source =
        '''[General]
proxy-test-url = https://probe.example/204?key=1&key=2
test-timeout = 3
${_surge.replaceFirst('select, edge, DIRECT', 'url-test, edge, url=http://legacy.example, tolerance=0')}
''';
    await check(source);
    final group = ConfigConverter.parseProxyConfig(source).proxyGroups.first;
    expect(group.url, 'https://probe.example/204?key=1&key=2');
    expect(group.timeoutMs, 3000);
    expect(group.interval, 600);
    expect(
      () => SubscriptionContent.prepare(
        source.replaceFirst('tolerance=0', 'tolerance=0, timeout=2'),
      ),
      throwsFormatException,
    );
  });

  test('VMess JSON and Base64 lists preserve TLS flags and reject contradictory aliases', () async {
    String link(String fields) {
      final value =
          '{"add":"edge.example","port":443,"id":"186d9288-78d7-48a7-9415-49aca63c5cc6",'
          '"tls":"tls","net":"ws","path":"/probe","alpn":["http/1.1"],$fields}';
      return 'vmess://${base64Url.encode(utf8.encode(value))}#Edge';
    }

    for (final (key, value, skipped) in [
      ('allowInsecure', 'true', true),
      ('insecure', '"0"', false),
      ('skip-cert-verify', '1', true),
    ]) {
      final input = link('"$key":$value');
      final list = base64.encode(utf8.encode(input));
      final prepared = SubscriptionContent.prepareForImport(list);
      expect(prepared.unverifiedNodes, skipped ? 1 : 0);
      expect(ProfileQrPayload.parse(input)?.text, input);
      final node = jsonDecode(prepared.content)['proxies'].single;
      expect(node['name'], 'Edge');
      expect(node['skip-cert-verify'], skipped);
      expect(node['alpn'], ['http/1.1']);
      await check(prepared.content);
    }
    for (final fields in [
      '"allowInsecure":true,"insecure":false',
      '"insecure":false,"insecure":true',
      '"insecure":"off"',
    ]) {
      expect(
        () => SubscriptionContent.prepare(link(fields)),
        throwsFormatException,
      );
    }
  });

  test('SIP003 URIs and sing-box use the same plugin fields and reject unknown flags', () async {
    final credentials = base64Url.encode(utf8.encode('aes-128-gcm:pass+word'));
    String link(String plugin) =>
        'ss://$credentials@edge.example:8443/?plugin=${Uri.encodeComponent(plugin)}#Edge';
    for (final (plugin, args, expected) in [
      (
        'obfs-local',
        'obfs=tls;obfs-host=front.example',
        <String, dynamic>{'mode': 'tls', 'host': 'front.example'},
      ),
      (
        'v2ray-plugin',
        r'tls;host=front.example;path=/ws?x=a+b\;c;mux=0',
        <String, dynamic>{
          'tls': true,
          'host': 'front.example',
          'path': '/ws?x=a+b;c',
          'mux': false,
        },
      ),
    ]) {
      final source = SubscriptionContent.prepare(link('$plugin;$args'));
      final sing = jsonEncode({
        'outbounds': [
          {
            'type': 'shadowsocks',
            'tag': 'Edge',
            'server': 'edge.example',
            'server_port': 8443,
            'method': 'aes-128-gcm',
            'password': 'pass+word',
            'plugin': plugin,
            'plugin_opts': args,
          },
        ],
      });
      for (final text in [source, sing]) {
        await check(text);
        final options = ConfigConverter.parseClashConfig(text)
            .proxies
            .single
            .options;
        expect(options['plugin-opts'], expected);
        expect(options['password'], 'pass+word');
      }
    }
    for (final bad in [
      'other',
      'obfs-local;mode=http;obfs=tls',
      'v2ray-plugin;tls;tls=false',
      'v2ray-plugin;tls;skip-cert-verify',
      'v2ray-plugin;mode=quic',
      'v2ray-plugin;server',
    ]) {
      expect(
        () => SubscriptionContent.prepare(link(bad)),
        throwsFormatException,
      );
    }
  });

  for (final (name, source) in [('sing-box', _sing), ('Surge', _surge)]) {
    test('$name preserves source and routes the default selector', () async {
      await check(source);
      expect(_members(source, 'Pool'), ['edge', 'DIRECT']);
      expect(ConfigConverter.convertClashYaml(source)['rules'], hasLength(2));
    });
  }
  test(
    'manual transports and Hysteria 2 options use the subscription validators',
    () async {
      for (final transport in ['ws', 'grpc', 'h2', 'httpupgrade', 'xhttp']) {
        final text = CustomNode.compose(
          NodeKind.vless,
          {
            'server': 'edge.example',
            'port': '443',
            'name': 'edge',
            'uuid': '186d9288-78d7-48a7-9415-49aca63c5cc6',
            'host': 'edge.example',
            'path': transport == 'grpc' ? 'sync' : '/ws',
            'packetEncoding': 'xudp',
            'xhttpMode': 'auto',
          },
          tls: true,
          network: transport,
          vision: false,
          fingerprint: 'chrome',
        );
        await check(text);
        final restored = CustomNode.restore(ManualNodes.read(text).single);
        expect(restored?.network, transport);
        expect(restored?.fields['host'], 'edge.example');
        expect(restored?.fields['packetEncoding'], 'xudp');
      }
      final text = CustomNode.compose(
        NodeKind.hysteria2,
        {
          'server': 'edge.example',
          'port': '443',
          'name': 'hy',
          'password': 'fixture',
          'alpn': 'h3',
          'up': '12',
          'down': '48',
          'obfsPassword': 'fixture',
        },
        tls: true,
        network: 'tcp',
        vision: false,
        fingerprint: '',
        skipVerification: true,
      );
      await check(text);
      expect(SubscriptionContent.prepareForImport(text).unverifiedNodes, 1);
      final restored = CustomNode.restore(ManualNodes.read(text).single);
      expect(restored?.skipVerification, isTrue);
      expect(restored?.fields['obfsPassword'], 'fixture');
    },
  );

  test(
    'WireGuard manual form round-trips dual stack and peer credentials',
    () async {
      final fields = {
        'name': 'WireGuard peer',
        'server': '192.0.2.1',
        'port': '51820',
        'private-key': base64Encode(List.filled(32, 1)),
        'public-key': base64Encode(List.filled(32, 2)),
        'preshared-key': base64Encode(List.filled(32, 3)),
        'ip': '10.0.0.2/32',
        'ipv6': 'fd00::2/128',
        'mtu': '1380',
        'reserved': '0, 10, 255',
        'dns': '10.0.0.1, fd00::1',
      };
      String make(Map<String, String> options) => CustomNode.compose(
        NodeKind.wireguard,
        options,
        tls: false,
        network: 'tcp',
        vision: false,
        fingerprint: '',
      );
      final text = make(fields);
      await check(text);
      final node = ManualNodes.read(text).single;
      final options = jsonDecode(node.options) as Map;
      expect(options['remote-dns-resolve'], isTrue);
      expect(options['reserved'], [0, 10, 255]);
      expect(options.containsKey('password'), isFalse);
      expect(options.containsKey('tls'), isFalse);
      final shuffled = jsonEncode(
        Map.fromEntries(options.entries.toList().reversed),
      );
      final form = CustomNode.restore((
        name: node.name,
        type: node.type,
        options: shuffled,
      ));
      expect(make(form!.fields), text);
      expect(
        CustomNode.restore((
          name: node.name,
          type: node.type,
          options: jsonEncode({...options, 'icon': 'custom'}),
        )),
        isNull,
      );
      for (final bad in [
        {'ip': '', 'ipv6': ''},
        {'reserved': '2, 3, 256'},
        {'dns': 'invalid'},
        {'mtu': '900'},
        {'private-key': 'invalid'},
      ]) {
        expect(() => make({...fields, ...bad}), throwsFormatException);
      }
    },
  );

  test(
    'static dialers preserve public tags and execute entry before exit',
    () async {
      const yaml = '''proxies:
  - {name: exit, type: http, server: last.example, port: 3128, dialer-proxy: middle}
  - {name: middle, type: socks5, server: middle.example, port: 1080, dialer_proxy: entry}
  - {name: entry, type: socks5, server: first.example, port: 1080}
proxy-groups: [{name: Pool, type: select, proxies: [exit, entry]}]
rules: ['MATCH,exit']
''';
      await check(yaml);
      final config = ConfigConverter.convertClashYaml(
        yaml,
        requireCompleteRules: true,
      );
      final outbounds = {
        for (final node in config['outbounds']) node['tag']: node,
      };
      expect(outbounds['exit']['outbound_type'], 'relay-chain');
      expect(_members(yaml, 'exit').map((name) => outbounds[name]['server']), [
        'first.example',
        'middle.example',
        'last.example',
      ]);
      expect(_members(yaml, 'GLOBAL'), ['exit', 'middle', 'entry']);
      expect(_members(yaml, 'Pool'), ['exit', 'entry']);
      expect(config['rules'][0]['outbound'], 'exit');
      final preview = ConfigConverter.parseProxyConfig(yaml);
      expect(preview.proxies.map((n) => n.name), ['exit', 'middle', 'entry']);
      expect(preview.proxyGroups.map((g) => g.name), ['Pool', 'GLOBAL']);
      for (final bad in [
        'exit',
        'missing',
        'Pool',
        'middle, detour: entry',
        'middle, udp: true',
        'middle, tls: true',
      ]) {
        expect(
          () => SubscriptionContent.prepare(
            yaml.replaceFirst('dialer-proxy: middle', 'dialer-proxy: $bad'),
          ),
          throwsFormatException,
          reason: bad,
        );
      }
      final privateTag = _members(yaml, 'exit').last;
      expect(
        () => SubscriptionContent.prepare(
          yaml.replaceFirst('MATCH,exit', 'MATCH,$privateTag'),
        ),
        throwsFormatException,
      );
    },
  );

  test('flow YAML retains plain URL and comment-like password characters', () async {
    for (final value in [
      'https://example.invalid/a',
      'key/*secret*/end',
      'a//b',
      '/*secret*/',
    ]) {
      final source =
          '''{"outbounds": [{"type": "http", "server": "edge.example", "server_port": 3128, "username": "user", "password": $value}]}''';
      await check(source);
      expect(
        ConfigConverter.parseClashConfig(source)
            .proxies
            .single
            .options['password'],
        value,
      );
    }
  });

  test('sing-box comments preserve the source and escaped delimiters in credentials', () async {
    const source =
        r'''// proxy-providers in a comment must not trigger downloads
    { /* 路由 🌍 */
      "outbounds": [
        {"type": "http", "tag":"edge", "server":"edge.example", "server_port":3128,
          "username":"user", "password":"a\"//b/*c*/\\d"} // closing bracket follows
      ],
      "route": {"rules": [/*empty*/], "final":"edge"}
    } // EOF''';
    await check(source);
    expect(ProfileQrPayload.parse(source)?.text, source);
    expect((await ProxyProviderService.resolve(source)).snapshot, isNull);
    final node = ConfigConverter.parseClashConfig(source).proxies.single;
    expect(node.options['password'], r'a"//b/*c*/\d');
    expect(
      () => SubscriptionContent.prepare('$source\n/*'),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.prepare(
        source.replaceFirst('"route":', '"route":{}, "route":'),
      ),
      throwsA(anything),
    );
  });

  test('sing-box detour, nested inversion and destination alternatives survive native compilation', () async {
    const input = '''{
      "outbounds":[
        {"type":"http","tag":"exit","server":"last.example","server_port":3128,"detour":"entry"},
        {"type":"socks","tag":"entry","server":"first.example","server_port":1080},
        {"type":"direct","tag":"local"}
      ],
      "route":{"rules":[
        {"type":"logical","mode":"and","rules":[
          {"domain":"example.org","domain_suffix":[".example.net"],"ip_cidr":"192.0.2.1"},
          {"port":443,"port_range":["8000:8100"],"invert":true}
        ],"outbound":"exit"}
      ],"final":"local"}
    }''';
    await check(input);
    final rules = ConfigConverter.convertClashYaml(input)['rules'];
    expect(rules[0]['rule_type'], 'and');
    final children = rules[0]['rules'];
    expect(children[0]['type'], 'or');
    expect(children[0]['rules'].map((r) => r['payload']), [
      'example.org',
      '*.example.net',
      '192.0.2.1/32',
    ]);
    expect(children[1]['type'], 'not');
    expect(children[1]['rules'][0]['rules'].last['payload'], '8000-8100');
    expect(rules.last['outbound'], 'DIRECT');
    expect(_members(input, 'exit').first, 'entry');
    expect(
      () => SubscriptionContent.prepare(
        input.replaceFirst('8000:8100', '9000:8000'),
      ),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.prepare(
        input.replaceFirst('"port":443', '"outbound":"local","port":443'),
      ),
      throwsFormatException,
    );
    final surge = _surge.replaceFirst(
      '[Proxy Group]',
      'last = http, last.example, 3128, underlying-proxy=edge\n[Proxy Group]',
    );
    await check(surge);
    expect(_members(surge, 'last').first, 'edge');
  });

  test(
    'sing-box private address predicates preserve source and destination scope',
    () async {
      const source = '''{
      "outbounds":[{"type":"direct","tag":"local"}],
      "route":{"rules":[
        {"domain":"example.org","ip_is_private":true,"source_ip_is_private":true,
         "source_ip_cidr":"192.0.2.4","outbound":"local"},
        {"ip_is_private":false,"ip_cidr":"2001:db8::1","outbound":"local"},
        {"action":"reject"}
      ]}
    }''';
      await check(source);
      final rules = ConfigConverter.convertClashYaml(source)['rules'] as List;
      expect(rules, hasLength(3));
      expect(rules.first['rule_type'], 'and');
      final branches = rules.first['rules'] as List;
      expect(branches.map((r) => r['type']), ['or', 'or']);
      final dst = branches.first['rules'] as List;
      final src = branches.last['rules'] as List;
      expect(dst.first['type'], 'domain');
      expect(
        dst
            .skip(1)
            .every((r) => r['type'] == 'ip_cidr' && r['no_resolve'] == true),
        isTrue,
      );
      expect(
        src.every((r) => r['type'] == 'src_ip_cidr' && r['no_resolve'] == null),
        isTrue,
      );
      expect(src.last['payload'], '192.0.2.4/32');
      final ranges = dst.skip(1).map((r) => r['payload']);
      expect(
        ranges,
        containsAll([
          '0.0.0.0/32',
          '127.0.0.0/8',
          '224.0.0.0/4',
          'fc00::/7',
          'ff00::/8',
        ]),
      );
      expect(ranges, isNot(contains('100.64.0.0/10')));
      expect(rules[1]['no_resolve'], isTrue);
      expect(rules[1]['payload'], '2001:db8::1/128');
      expect(rules.last['rule_type'], 'match');
      expect(rules.last['outbound'], 'REJECT');
      for (final invalid in [
        source.replaceFirst('"ip_is_private":true', '"ip_is_private":"yes"'),
        source.replaceFirst(
          '"action":"reject"',
          '"invert":true,"action":"reject"',
        ),
        source.replaceFirst(
          '"action":"reject"',
          '"ip_is_private":false,"action":"reject"',
        ),
      ]) {
        expect(
          () => SubscriptionContent.prepare(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'sing-box HTTP over TLS retains the tunnel method, hosts and headers',
    () async {
      const source = '''{
      "outbounds":[{"type":"vless","tag":"edge","server":"edge.example","server_port":443,
        "uuid":"11111111-1111-4111-8111-111111111111",
        "tls":{"enabled":true,"server_name":"front.example","alpn":"h2"},
        "transport":{"type":"http","host":["one.example","two.example"],"method":"POST","path":"/stream","headers":{"X-Test":["one"]}}}]
    }''';
      await check(source);
      final wire = ConfigConverter.convertClashYaml(source);
      final options = jsonDecode(
        (wire['outbounds'] as List).singleWhere(
          (n) => n['tag'] == 'edge',
        )['options'],
      );
      expect(options['network'], 'h2');
      expect(options['h2-opts'], {
        'method': 'POST',
        'path': '/stream',
        'host': ['one.example', 'two.example'],
        'headers': {'X-Test': 'one'},
      });
      for (final invalid in [
        source.replaceFirst('["one"]', '["one", "two"]'),
        source.replaceFirst('"http"', '"h2"'),
        source.replaceFirst('"enabled":true', '"enabled":false'),
        _sing.replaceFirst('"domain_suffix"', '"inbound"'),
        _sing.replaceFirst('"domain_suffix"', '"rule_set"'),
      ]) {
        expect(
          () => SubscriptionContent.prepare(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test('QR discovers remote lists offline, constrains size and scopes headers to their origin', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => provider.close(force: true));
      addTearDown(() => other.close(force: true));
      final origin = 'http://127.0.0.1:${provider.port}';
      const payload =
          'proxies: [{name: 香港, type: socks5, server: edge.example, port: 1080}]';
      final headers = <String?>[];
      provider.listen((req) async {
        headers.add(req.headers.value('x-test'));
        await req.response.redirect(
          Uri.parse(
            req.uri.path == '/start'
                ? '/next'
                : 'http://127.0.0.1:${other.port}/nodes',
          ),
        );
      });
      other.listen((req) async {
        headers.add(req.headers.value('x-test'));
        req.response.add(utf8.encode(payload));
        await req.response.close();
      });
      final source =
          '''proxy-providers:
  p: {type: http, url: $origin/start, header: {X-Test: [one]}, size-limit: ${utf8.encode(payload).length}}
proxy-groups: [{name: Pool, type: select, use: [p]}]
rules: ['MATCH,Pool']
''';
      final scan = ProfileQrPayload.parse(source)!;
      expect(scan.text, source);
      expect(scan.providerOrigins, [origin]);
      expect(headers, isEmpty);
      final resolved = await ProxyProviderService.resolve(source);
      expect(headers, ['one', 'one', null]);
      expect(_members(resolved.snapshot!, 'Pool'), ['香港']);
      await expectLater(
        ProxyProviderService.resolve(
          source.replaceFirst(
            'size-limit: ${utf8.encode(payload).length}',
            'size-limit: ${payload.length}',
          ),
        ),
        throwsA(isA<SubscriptionTooLarge>()),
      );
      await expectLater(
        ProxyProviderService.resolve(
          source,
          origin: Uri.parse('https://profile.example/'),
        ),
        throwsFormatException,
      );
      expect(
        ProfileQrPayload.parse(source.replaceFirst('X-Test:', 'Host:')),
        isNull,
      );
    }, _Loopback());
  });

  test('scheduled providers reuse only unexpired lists and isolate external credentials', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-lists-');
    addTearDown(() => dir.delete(recursive: true));
    final file = '${dir.path}/config.yaml';
    final early = File('${dir.path}/early');
    final later = File('${dir.path}/later');
    const source = '''proxy-providers:
  fast: {type: file, path: early, interval: "60", size-limit: "4096"}
  slow: {type: file, path: later, interval: 86400}
proxy-groups: [{name: Pool, type: select, use: [fast,slow]}]
rules: ['MATCH,Pool']''';
    String payload(String name) => base64Encode(
      utf8.encode(
        'proxies: [{name: $name, type: socks5, server: edge.example, port: 1080}]',
      ),
    );
    await early.writeAsString(payload('first'));
    await later.writeAsString(payload('cached'));
    for (final invalid in ['-1', '1.5', '0x20', '2147483648']) {
      await expectLater(
        ProxyProviderService.resolve(
          source.replaceFirst('"60"', '"$invalid"'),
          localFile: file,
        ),
        throwsFormatException,
      );
    }
    final initial = await ProxyProviderService.resolve(source, localFile: file);
    expect(initial.refreshAt.first, lessThan(initial.refreshAt.last));
    final profile = ProfileConfig.fromJson(
      ProfileConfig(
        id: 'p',
        name: 'n',
        type: 'file',
        source: file,
        providerRevision: 1,
        providerRefreshAt: initial.refreshAt,
      ).toJson(),
    );
    expect(profile.autoUpdate, isTrue);
    expect(profile.providerRefreshAt, initial.refreshAt);
    await later.delete();
    await early.writeAsString(payload('updated'));
    final previous = (
      snapshot: initial.snapshot!,
      refreshAt: [1, profile.providerRefreshAt.last],
    );
    final update = await ProxyProviderService.resolve(
      source,
      localFile: file,
      previous: previous,
    );
    expect(_members(update.snapshot!, 'Pool'), ['updated', 'cached']);
    expect(update.refreshAt.last, initial.refreshAt.last);
    await check(update.snapshot!);
    await early.writeAsString(
      '# provider notes\nsocks5://edge.example:1080#linked\n',
    );
    final links = await ProxyProviderService.resolve(
      source,
      localFile: file,
      previous: previous,
    );
    expect(_members(links.snapshot!, 'Pool'), ['linked', 'cached']);
    await check(links.snapshot!);
    await early.writeAsString(
      'proxies: [{name: unsafe, type: ikev2, server: edge.example, port: 500, private-key: ./client.key}]',
    );
    await expectLater(
      ProxyProviderService.resolve(source, localFile: file, previous: previous),
      throwsFormatException,
    );
    expect(ProfileQrPayload.parse(base64Encode(utf8.encode(source))), isNull);
    final remote = source.replaceAll(
      'type: file, path: ',
      'type: http, url: https://provider.example/',
    );
    expect(
      ProfileQrPayload.parse(base64Encode(utf8.encode(remote)))
          ?.providerOrigins,
      ['https://provider.example'],
    );
  });

  test(
    'sing-box typed DNS, single WireGuard peer and defaults reach the engine',
    () async {
      const source = '''{
      "endpoints":[{"type":"wireguard","tag":"wg","address":["10.1.0.2/32"],
        "private_key":"AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=",
        "peers":[{"address":"192.0.2.1","port":51820,"allowed_ips":["0.0.0.0/0"],
        "public_key":"AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI="}]}],
      "dns":{"servers":[{"type":"https","tag":"primary","server":"1.1.1.1"},
        {"type":"tls","tag":"other","server":"9.9.9.9"}],
        "rules":[{"domain_suffix":["example.org"],"server":"other"}],"final":"primary"},
      "outbounds":[{"type":"direct"}],"route":{"final":"wg"}
    }''';
      await check(source);
      final config = ConfigConverter.convertClashYaml(source);
      expect(config['rules'].last['outbound'], 'wg');
      expect(config['dns']['nameserver_policy']['example.org'], [
        'tls://9.9.9.9',
      ]);
      for (final invalid in [
        source.replaceFirst('0.0.0.0/0', '10.0.0.0/8'),
        source.replaceFirst('"final":"primary"', '"final":"unknown"'),
      ]) {
        expect(
          () => SubscriptionContent.prepare(invalid),
          throwsFormatException,
        );
      }
    },
  );

  test('sing-box local listeners and SRS files require file authority and retain their tags', () async {
    final root = await Directory.systemTemp.createTemp('arcadia-rules-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/ports.srs');
    await file.writeAsBytes([
      83,
      82,
      83,
      1,
      ...zlib.encode([1, 0, 9, 1, 1, 187, 255, 0]),
    ]);
    final service = RuleProviderService(
      storageRoot: () async => root,
      srsValidator: ({required bytes, required behavior}) async {
        expect(behavior, 'classical');
        expect(bytes, await file.readAsBytes());
        return 1;
      },
    );
    addTearDown(service.dispose);
    final source = jsonEncode({
      'inbounds': [
        {
          'type': 'mixed',
          'tag': 'office',
          'listen': '127.0.0.1',
          'listen_port': 17080,
        },
      ],
      'outbounds': [
        {'type': 'direct', 'tag': 'local'},
      ],
      'route': {
        'rule_set': [
          {
            'type': 'local',
            'tag': 'ports',
            'path': file.path,
            'format': 'binary',
          },
        ],
        'rules': [
          {'inbound': 'office', 'rule_set': 'ports', 'action': 'reject'},
        ],
        'final': 'local',
      },
    });
    expect(() => SubscriptionContent.prepare(source), throwsFormatException);
    expect(
      SubscriptionContent.prepare(source, allowLocalListeners: true),
      source,
    );
    final report = await service.prepare(
      'local',
      source,
      allowLocalFiles: true,
    );
    expect(report.paths.keys, ['ports']);
    final config = ConfigConverter.convertClashYaml(
      source,
      allowLocalListeners: true,
      requireCompleteRules: true,
      ruleProviderPaths: report.paths,
    );
    expect(config['inbounds'].single['tag'], 'office');
    expect(config['rule_providers'].single['path'], report.paths['ports']);
    if (native.isNotEmpty) {
      expect(await core.testConfig(configJson: jsonEncode(config)), isTrue);
    }
  });

  test(
    'HTTP fallback payload is for transient failures on the first import only',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final config =
            '''proxy-providers:
  sample:
    type: http
    url: http://127.0.0.1:${server.port}/list
    proxy: DIRECT
    interval: 300
    payload: [{name: on-device, type: socks5, server: edge.example, port: 1080}]
proxy-groups: [{name: Pool, type: select, use: [sample]}]
rules: ['MATCH,Pool']''';
        var status = 503;
        server.listen((req) async {
          req.response.statusCode = status;
          req.response.write(
            'proxies: [{name: current, type: http, server: edge.example, port: 3128}]',
          );
          await req.response.close();
        });
        final seed = await ProxyProviderService.resolve(
          config,
          initialImport: true,
        );
        expect(_members(seed.snapshot!, 'Pool'), ['on-device']);
        expect(seed.refreshAt.single, greaterThan(0));
        await expectLater(
          ProxyProviderService.resolve(config),
          throwsA(isA<SubscriptionStatus>()),
        );
        status = 401;
        await expectLater(
          ProxyProviderService.resolve(config, initialImport: true),
          throwsA(isA<SubscriptionStatus>()),
        );
        status = 200;
        final current = await ProxyProviderService.resolve(
          config,
          initialImport: true,
        );
        expect(_members(current.snapshot!, 'Pool'), ['current']);
        await expectLater(
          ProxyProviderService.resolve(
            config.replaceFirst('proxy: DIRECT', 'proxy: absent'),
            initialImport: true,
          ),
          throwsFormatException,
        );
      }, _Loopback());
    },
  );

  test('quoted YAML and JSON keys cannot inject merged options', () {
    for (final source in [
      '{"<<":{"password":"value"}}',
      "'<<': {password: value}",
      '!!str <<: {password: value}',
    ]) {
      expect(profileYamlValue(loadProfileYaml(source)), {
        '<<': {'password': 'value'},
      });
    }
  });

  test(
    'external lists expand root merges before selecting or rejecting keys',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'arcadia-provider-merge-',
      );
      addTearDown(() => dir.delete(recursive: true));
      const source =
          '''proxy-providers: {local: {type: file, path: ./list.yaml}}
proxy-groups: [{name: Pool, type: select, use: [local]}]
rules: ['MATCH,Pool']''';
      final file = File('${dir.path}/list.yaml');
      Future<ProviderSnapshot> resolve() => ProxyProviderService.resolve(
        source,
        localFile: '${dir.path}/main.yaml',
      );
      const nodes = '''defaults: &defaults {type: http, server: edge.example, port: 8080, username: user, password: 01234}
list: &list
  proxies: [{<<: *defaults, name: inherited}, {<<: *defaults, name: explicit, password: "01234"}]
<<: *list
''';
      await file.writeAsString(nodes);
      final snapshot = (await resolve()).snapshot!;
      expect(_members(snapshot, 'Pool'), ['inherited', 'explicit']);
      expect(
        ConfigConverter.parseClashConfig(snapshot).proxies
            .map((node) => node.options['password']),
        ['668', '01234'],
      );
      await check(snapshot);
      await file.writeAsString(
        '''<<: {proxy-providers: {nested: {type: file, path: ./next.yaml}}}
proxies: [{type: http, name: edge, server: edge.example, port: 8080}]
''',
      );
      await expectLater(resolve(), throwsFormatException);
    },
  );

  test('only a local file can refer to node files within its directory', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-local-');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/nodes.yaml').writeAsString(
      'proxies: [{name: edge, type: socks5, server: edge.example, port: 1080}]',
    );
    const source = '''proxy-providers: {local: {type: file, path: ./nodes.yaml}}
proxy-groups: [{name: Pool, type: select, use: [local]}]
rules: ['MATCH,Pool']''';
    final file = '${dir.path}/main.yaml';
    final resolved = await ProxyProviderService.resolve(
      source,
      localFile: file,
    );
    expect(_members(resolved.snapshot!, 'Pool'), ['edge']);
    await File('${dir.path}/nodes.yaml')
        .writeAsString('/* remote list */\n$_sing');
    final jsonc = await ProxyProviderService.resolve(source, localFile: file);
    expect(_members(jsonc.snapshot!, 'Pool'), ['edge']);
    await check(jsonc.snapshot!);
    await expectLater(
      ProxyProviderService.resolve(source),
      throwsFormatException,
    );
    await expectLater(
      ProxyProviderService.resolve(
        source.replaceFirst('./', '../'),
        localFile: file,
      ),
      throwsFormatException,
    );
  });

  test('provider-only refresh, reorder, restart and failed updates preserve independent profiles', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final dir = await Directory.systemTemp.createTemp('arcadia-snapshot-');
      addTearDown(() => dir.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final store = StorageService.instance;
      await store.init();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final source =
          '''# keep me
proxy-providers: {remote: {type: http, url: $base/nodes, path: ignored.yaml}}
proxy-groups: [{name: Pool, type: select, use: [remote]}]
rules: ['MATCH,Pool']
''';
      String nodes(String name) =>
          'proxies: [{name: $name, type: socks5, server: edge.example, port: 1080}]';
      var payload = nodes('first');
      final waiting = Completer<void>();
      final release = Completer<void>();
      server.listen((req) async {
        if (req.uri.path == '/nodes' &&
            payload == nodes('second') &&
            !waiting.isCompleted) {
          waiting.complete();
          await release.future;
        }
        req.response.write(req.uri.path == '/nodes' ? payload : source);
        await req.response.close();
      });
      final provider = ProfilesProvider(
        validateConfig: (s) async =>
            native.isEmpty || await core.testConfig(configJson: s),
      );
      addTearDown(provider.dispose);
      await provider.loadProfiles();
      expect(
        await provider.addProfileFromUrl('remote', '$base/profile'),
        isTrue,
        reason: provider.error,
      );
      final id = provider.profiles.single.id;
      expect(await provider.selectProfile(id), isTrue);
      expect(
        await provider.addProfileFromFile('local', 'manual', nodes('local')),
        isTrue,
      );
      final local = provider.profiles.last.id;
      payload = nodes('second');
      final updating = provider.updateProfile(id);
      await waiting.future.timeout(const Duration(seconds: 5));
      expect(await provider.saveProfileOrder([local, id]), isTrue);
      release.complete();
      expect(await updating, isTrue, reason: provider.error);
      expect(await provider.saveProfileOrder([id, id]), isFalse);
      expect(await provider.saveProfileOrder(['stale', id]), isFalse);
      payload = '<html>failed</html>';
      expect(await provider.updateProfile(id), isFalse);
      final restart = ProfilesProvider();
      addTearDown(restart.dispose);
      await restart.loadProfiles();
      expect(restart.profiles.map((p) => p.id), [local, id]);
      expect(restart.activeProfileId, id);
      expect(await store.getProfileConfig(id), source);
      expect(await store.getProfileConfig(local), nodes('local'));
      expect(_members((await store.getEffectiveProfileConfig(id))!, 'Pool'), [
        'second',
      ]);
      expect(
        dir.listSync(recursive: true).where((f) => f.path.endsWith('.nodes')),
        hasLength(1),
      );
      await restart.deleteProfile(id);
      expect(
        dir.listSync(recursive: true).where((f) => f.path.endsWith('.nodes')),
        isEmpty,
      );
    }, _Loopback());
  });
}
