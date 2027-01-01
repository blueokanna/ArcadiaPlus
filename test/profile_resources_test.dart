import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_document.dart';
import 'package:arcadiaplus/src/services/profile_policy.dart';
import 'package:arcadiaplus/src/services/profile_rule_overrides.dart';
import 'package:arcadiaplus/src/services/profile_worker.dart';
import 'package:arcadiaplus/src/services/rule_document.dart';
import 'package:arcadiaplus/src/services/rule_resource.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:arcadiaplus/src/widgets/profile_copy_dialog.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';

// A single-page module with alloc -> 0 and transform -> input length.
// Replace just the function bodies to test cancellation and invalid output.
Uint8List _module([String code = '0a0c02040041000b05002001ad0b']) {
  const header =
      '0061736d01000000010c0260017f017f60027f7f017e'
      '03030200010503010001071e03066d656d6f7279020005616c6c6f630000'
      '097472616e73666f726d0001';
  final hex = header + code;
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

const base = '''
proxies: [{name: home, type: socks5, server: 192.0.2.1, port: 1080}]
rules: ['MATCH,home']
''';
const rule = 'DOMAIN-SUFFIX,example.org,REJECT';
const mappings = '''
[Host]
api.example.org = 192.0.2.2, 2001:db8::9, 192.0.2.2
*.cdn.example.org = server:https://1.1.1.1/dns-query
''';
const realIp = '''[General]
always-real-ip = %APPEND% clock.example.org, *.push.example.org
always-real-ip = %INSERT% api?.example.org
dns_exclusion_list = _service._tcp.example.org
''';
const orderedDns = '''[Host]
*.stream.test = server:1.1.1.1
api.stream.test = server:9.9.9.9
img-?.*.test = server:1.1.1.1
''';
const quantumultDns = '''[general]
use-local-host-item-for-proxy = true
[dns]
no-ipv6
server = 192.0.2.1
doh-server = https://resolver.example:8443/path%2Fa?key=one
doq-server = quic://[2001:db8::53]
address = /static.example/192.0.2.88
alias = /App.Example./static.example
server = /*.private.example/[2001:db8::1]:5353
doh-server = /api.private.example/https://192.0.2.22/dns-query
''';
const dnsBase = '''${base}hosts:
  Resolver.Example.: [192.0.2.53, '2001:db8::54', 192.0.2.53]
''';
const native = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
const workerPath = String.fromEnvironment('PROFILE_WORKER_TEST');
const httpRoutes = r'''[Rule]
USER-AGENT,"Demo?, (*",REJECT-DROP
URL-REGEX,"^http://example\.org/(a|b),x$",REJECT-TINYGIF,extended-matching
AND,((HTTP-METHOD,GET/HEAD),(DOMAIN-SUFFIX,example.org,extended-matching)),home
DOMAIN,early.example,REJECT-NO-DROP,pre-matching
''';
const extended = '''
proxies:
  - {name: s1, type: shadowtls, version: 1, sni: cover.test, server: node.test, port: 443}
  - {name: s2, type: shadowtls, version: 2, sni: cover.test, password: demo, server: node.test, port: 443}
  - {name: h3, type: naive+quic, server: node.test, port: 443, alpn: [h3], udp: true, udp-over-tcp: true, extra-headers: {X-Test: value}}
  - {name: sn, type: snell, server: node.test, port: 443, psk: test, version: 6, mode: unshaped, udp: true}
  - {name: mi, type: mieru, server: node.test, port: 443, protocol: tcp, username: test, password: pass, udp: true, low-entropy-mode: 48, low-entropy-rotation: -1}
  - {name: sh, type: ssh, server: node.test, port: 22, username: test, password: pass, host-key: 'SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', udp: true, udp-tunnel-ipv4: 10.0.0.3, udp-tunnel-ipv6: '2001:db8::3', udp-tunnel-mtu: 1280}
  - {name: vpn, type: sstp, server: vpn.test, username: test, password: pass, auth: pap, ipv6-address: link-local, mtu: 1400}
  - {name: wg, type: wireguard, server: 192.0.2.1, port: 51820, privateKey: AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=, peer-public-key: AgICAgICAgICAgICAgICAgICAgICAgICAgICAgICAgI=, ip: 10.1.0.2/32, ipv6: '2001:db8::4/128', amnezia-wg-option: {jc: 1, jmin: 10, jmax: 30}}
rules: ['MATCH,h3']
''';

String shareLinks() {
  final body = jsonEncode({
    'h': 'example.org',
    'p': 443,
    'k': '01${'00' * 31}',
    'e': 'aes-128-gcm',
    'hd': true,
    'n': 'grid',
  });
  return 'sudoku://${base64Url.encode(utf8.encode(body)).replaceAll('=', '')}\nnaive+quic://one:p%40ss@edge.test?sni=example.org&extra-headers=X-Foo%3A%20bar#naive';
}

class _LiveHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('live public resource indexes', () async {
    final proxy = Platform.environment['RULE_INDEX_PROXY'];
    IOClient transport() => IOClient(
      _LiveHttp().createHttpClient(null)
        ..findProxy = (_) => proxy == null ? 'DIRECT' : 'PROXY $proxy',
    );
    for (final link in [
      RuleResource.surge,
      RuleResource.rules,
      RuleResource.clash,
    ]) {
      final text = await RuleResource.fetch(
        Uri.parse(link),
        clientFactory: transport,
      );
      final entries = RuleResource.parseIndex(text);
      expect(entries.length, greaterThan(50));
      expect(entries.map((e) => e.uri).toSet(), hasLength(entries.length));
      expect(entries.every((e) => e.uri.scheme == 'https'), isTrue);
      debugPrint('$link ${entries.length} entries');
    }
    for (final link in const [
      'https://son.zhiaon.top/m/apple-push-proxy.sgmodule',
      'https://raw.githubusercontent.com/Centralmatrix3/Matrix-io/master/Ruleset/Surge/5iTV.list',
      'https://raw.githubusercontent.com/blackmatrix7/ios_rule_script/master/rule/Loon/Apple/Apple.list',
    ]) {
      final body = await RuleResource.fetch(
        Uri.parse(link),
        clientFactory: transport,
      );
      final preview = RuleDocument.merge(('', body, 'Proxy'));
      expect(preview.omitted, isEmpty);
      final profile = ProfileRuleOverrides.compose((
        base.replaceAll('home', 'Proxy'),
        preview.text,
      ));
      ConfigConverter.validateSubscription(profile);
      debugPrint(
        '${Uri.parse(link).pathSegments.last} ${(jsonDecode(preview.text)['rules'] as List).length} rules',
      );
    }
  }, skip: !const bool.fromEnvironment('LIVE_RULE_INDEX'));
  test('local formats use one ordered routing table', () {
    for (final source in [
      rule,
      'rules:\n  - $rule',
      jsonEncode([rule]),
      jsonEncode({
        'payload': [rule],
      }),
      'rules = ["$rule"]',
      "[[rules]]\nmatch='DOMAIN-SUFFIX,example.org'\naction='reject'",
      '#!name=Surge\n[Rule]\n$rule',
      '#!name=Loon\n[Rule]\nHOST-SUFFIX,example.org,reject',
    ]) {
      final text = ProfileRuleOverrides.compose((base, source));
      expect(jsonDecode(text)['rules'], [rule, 'MATCH,home']);
      ConfigConverter.validateSubscription(text);
    }
  });
  test('mixed modules require a preview and preserve explicit actions', () {
    const text =
        '[Rule]\nDOMAIN,a.test,DIRECT\nIP-CIDR,192.0.2.0/24,no-resolve\n[Script]\na=type=http-response, script-path=https://example.org/a.js';
    expect(() => RuleDocument.parse(text), throwsFormatException);
    final preview = RuleDocument.merge((rule, text, 'REJECT'));
    expect(preview.omitted, ['script']);
    expect(jsonDecode(preview.text)['rules'], [
      'DOMAIN,a.test,DIRECT',
      'IP-CIDR,192.0.2.0/24,REJECT,no-resolve',
      rule,
    ]);
    expect(preview.text, isNot(contains('a.js')));
    expect(
      RuleDocument.parse('+.example.org\n192.0.2.1', target: 'REJECT')['rules'],
      [rule, 'IP-CIDR,192.0.2.1/32,REJECT'],
    );
  });
  test('rule syntax errors expose coordinates without the provider URL', () {
    const malformed =
        'rule-providers:\n  test: {url: "https://private.example/';
    expect(
      () => RuleDocument.parse(malformed),
      throwsA(
        isA<FormatException>()
            .having((e) => e.source, 'source', isNull)
            .having((e) => e.message, 'message', contains('line 2, column'))
            .having(
              (e) => e.toString(),
              'error',
              isNot(contains('private.example')),
            ),
      ),
    );
  });

  test('reject invalid imports atomically', () {
    for (final body in [
      'rules: []',
      '[Script]\nrun.js',
      'rules: [$rule]\nother: true',
      '<html>',
      'payload: []\nrules: []',
      'rules = ["a",1]',
      'a' * (RuleDocument.maxBytes + 1),
    ]) {
      expect(() => RuleDocument.parse(body), throwsA(anything));
    }
    final preset = RuleDocument.preset('cn');
    expect(
      () => RuleDocument.merge((preset, preset, null)),
      throwsFormatException,
    );
    expect(
      () => RuleDocument.merge(('', rule, 'a,REJECT')),
      throwsFormatException,
    );
  });
  test('module mappings and remote providers survive the editable preview', () {
    const module = '''$mappings
[Rule]
DOMAIN-SET,https://example.org/ads.list,reject
RULE-SET,https://example.org/vpn.list,home,no-resolve
DOMAIN-SET,https://example.org/ads.list,home
[Rewrite]
^https://example.org/ reject
''';
    final preview = RuleDocument.merge(('', module, null));
    expect(preview.omitted, ['rewrite']);
    final prepared = ProfileRuleOverrides.prepare((base, preview.text));
    final profile = jsonDecode(prepared.text);
    final dns = profile['dns'];
    expect(dns['hosts']['api.example.org'], '192.0.2.2,2001:db8::9');
    expect(dns['nameserver-policy']['*.*.cdn.example.org'], [
      'https://1.1.1.1/dns-query',
    ]);
    expect(prepared.providers, hasLength(2));
    final providers = profile['rule-providers'] as Map;
    final name = providers.keys.first;
    expect(providers[name]['behavior'], 'domain');
    expect(providers.values.last['behavior'], 'classical');
    expect(profile['rules'], [
      'RULE-SET,$name,REJECT',
      'RULE-SET,${providers.keys.last},home,no-resolve',
      'RULE-SET,$name,home',
      'MATCH,home',
    ]);
    ConfigConverter.validateSubscription(prepared.text);
    for (final text in [
      '[Host]\nx.test = server:system,10.0.0.53',
      '[Host]\nx.test = http://bad.test',
      '[Host]\nx.test = 1.1.1.1\nX.test. = 1.2.3.4',
      '[Host]\n*.test = 1.1.1.1\nx.test = 1.2.3.4',
      '[Host]\nx.test = server:1.1.1.1\n*.test = 1.2.3.4',
      '[Rule]\nDOMAIN-SET,http://evil.test/file,DIRECT',
      '[Rule]\nRULE-SET,https://user@evil.test/file,DIRECT',
      '[Rule]\nDOMAIN,a.test,{{policy}}',
      '[Script]\nurl=foo',
    ]) {
      expect(() => RuleDocument.merge(('', text, null)), throwsFormatException);
    }
    expect(
      () => ProfileRuleOverrides.compose((
        '${base}dns: {use-hosts: false}',
        mappings,
      )),
      throwsFormatException,
    );
  });
  test(
    'QX defaults, static pins and ordered policies survive a saved copy',
    () {
      final saved = RuleDocument.merge(('', quantumultDns, null));
      expect(saved.omitted, isEmpty);
      final composed = ProfileRuleOverrides.compose((dnsBase, saved.text));
      final config = ConfigConverter.convertClashYaml(
        composed,
        requireCompleteRules: true,
        recursiveDnsAddress: '127.0.0.1:5353',
        systemDnsServers: const ['10.0.0.53'],
      );
      final dns = config['dns'];
      expect(dns['nameservers'], [
        'https://192.0.2.53:8443/path%2Fa?key=one#resolver.example',
        'https://[2001:db8::54]:8443/path%2Fa?key=one#resolver.example',
        'quic://[2001:db8::53]',
      ]);
      expect(dns['ipv6'], isFalse);
      expect(dns['aliases'], {'app.example': 'static.example'});
      expect(dns['use_local_host_item_for_proxy'], isTrue);
      expect(dns['concurrent_encrypted_dns'], isTrue);
      expect(dns['hosts'], {
        'Resolver.Example.': '192.0.2.53,2001:db8::54',
        'static.example': '192.0.2.88',
      });
      expect(dns['nameserver_policy'], {
        'host-glob:1:*.private.example': ['[2001:db8::1]:5353'],
        'host-glob:2:api.private.example': ['https://192.0.2.22/dns-query'],
      });
      final routed = ProfileRuleOverrides.compose((
        dnsBase,
        '$quantumultDns[general]\nencrypted-dns-follow-outbound-mode=true',
      ));
      expect(ConfigConverter.convertClashYaml(routed)['dns']['nameservers'], [
        'https://resolver.example:8443/path%2Fa?key=one',
        'quic://[2001:db8::53]',
      ]);
    },
  );
  test('QX aliases validate the whole saved document and subscription', () {
    const first = '[dns]\nalias=/One.example./two.example';
    final saved = RuleDocument.merge((
      first,
      '[dns]\nalias=/TWO.example./three.example',
      null,
    ));
    final doc = ProfileRuleOverrides.compose((
      '${base}dns: {aliases: {three.example: end.example}}',
      saved.text,
    ));
    expect(ConfigConverter.convertClashYaml(doc)['dns']['aliases'], {
      'one.example': 'two.example',
      'two.example': 'three.example',
      'three.example': 'end.example',
    });
    for (final other in [
      'alias=/two.example/one.example',
      'alias=/ONE.EXAMPLE/other.example',
      'alias=/*.example/other.example',
      'alias=/other.example/127.0.0.1',
      'alias=/other.example/a.localhost.',
      'alias=/other.example/invalid..',
      'address=/one.example/192.0.2.1',
      'server=/*.example/10.0.0.53',
    ]) {
      expect(
        () => RuleDocument.merge((first, '[dns]\n$other', null)),
        throwsFormatException,
        reason: other,
      );
    }
    for (final conflict in [
      'use-hosts: false',
      'aliases: {two.example: One.example.}',
      'aliases: {one.example: other.example}',
      'hosts: {"+.example": 192.0.2.5}',
      'nameserver-policy: {"host-glob:6:o?e.example": [192.0.2.53]}',
    ]) {
      expect(
        () => ProfileRuleOverrides.compose(('${base}dns: {$conflict}', first)),
        throwsFormatException,
        reason: conflict,
      );
    }
    final graph = {for (var i = 0; i < 8; i++) 'n$i.test': 'n${i + 1}.test'};
    String config() => jsonEncode({
      'module-dns': {'aliases': graph},
    });
    expect(RuleDocument.parse(config())['module-dns']['aliases'], graph);
    graph['n8.test'] = 'n9.test';
    expect(() => RuleDocument.parse(config()), throwsFormatException);
  });
  test('isolated QX defaults reject conflicts and incomplete bootstrap', () {
    String compose(String rows, [String source = base]) =>
        ProfileRuleOverrides.compose((source, '[dns]\n$rows'));
    for (final rows in [
      'no-system',
      'no-ipv6\nno-ipv6',
      'no-system\nserver=192.0.2.1\nserver=/private.example/system',
      'no-system\nserver=192.0.2.1:0',
      'server=/x.example/255.255.255.255',
      'address=/x.example/127.0.0.1',
      'address=/x.example/[::ffff:7f00:1]',
      'doq-server=https://192.0.2.1/dns-query',
      'doh-server=https://dns.example/dns-query',
      'doh-server=https://name@192.0.2.1/dns-query',
      'doh-server=https://192.0.2.1/dns-query#proxy',
      'server=/*.bad?.test/192.0.2.1',
    ]) {
      expect(() => compose(rows), throwsFormatException, reason: rows);
    }
    const plain = 'no-system\nserver=10.0.0.53';
    for (final option in [
      'fallback: [192.0.2.1]',
      'enable: false',
      'nameserver: ["https://1.1.1.1/dns-query"]',
    ]) {
      expect(
        () => compose(plain, '${base}dns: {$option}'),
        throwsFormatException,
      );
    }
    for (final (rows, expected) in [
      (plain, '10.0.0.53:53'),
      ('doq-server=quic://192.0.2.53', 'quic://192.0.2.53'),
    ]) {
      final config = ConfigConverter.convertClashYaml(
        compose(rows),
        systemDnsServers: const ['192.0.2.54'],
        recursiveDnsAddress: '127.0.0.1:5353',
      );
      expect(config['dns']['nameservers'], [expected]);
      expect(config['dns']['concurrent_encrypted_dns'], isFalse);
    }
    expect(
      () => RuleDocument.merge((
        RuleDocument.preset('Google'),
        '[dns]\n$plain',
        null,
      )),
      throwsFormatException,
    );
    expect(
      () => RuleDocument.merge((
        '[dns]\nno-ipv6',
        'module-dns: {ipv6: false}',
        null,
      )),
      throwsFormatException,
    );
  });
  test('system DNS stays bound to the current network across saved copies', () {
    const source =
        '[dns]\nserver=192.0.2.53\nserver=/lan.example/system\n[Host]\nbase.example=server:syslib';
    final saved = RuleDocument.merge(('', source, null));
    final composed = ProfileRuleOverrides.compose((base, saved.text));
    final config = ConfigConverter.convertClashYaml(
      composed,
      systemDnsServers: const ['10.0.0.1'],
      recursiveDnsAddress: '127.0.0.1:5353',
    );
    expect(config['dns']['nameservers'], [
      '192.0.2.53:53',
      'system://physical',
    ]);
    expect(config['dns']['nameserver_policy'], {
      'lan.example': ['system://physical'],
      'base.example': ['system://physical'],
    });
    expect(jsonEncode(config), isNot(contains('10.0.0.1')));
    expect(
      () => ProfileRuleOverrides.compose((
        composed,
        '[dns]\nno-system\nserver=192.0.2.54',
      )),
      throwsFormatException,
    );
    expect(
      () => RuleDocument.merge((
        '[dns]\nno-system\nserver=192.0.2.53',
        '[Host]\nx.test=server:syslib',
        null,
      )),
      throwsFormatException,
    );
  });
  test('ordered resolvers retain precedence and reject shadowing pins', () {
    final saved = RuleDocument.merge(('', orderedDns, null)).text;
    final dns = ProfileRuleOverrides.document(
      '${base}dns: {nameserver-policy: {"host-glob:5:old.test": ["1.0.0.1"]}}',
      saved,
    )['dns'];
    expect(dns['nameserver-policy'], {
      'host-glob:5:old.test': ['1.0.0.1'],
      'host-glob:6:*.stream.test,host-glob:8:img-?.*.test': ['1.1.1.1'],
      'host-glob:7:api.stream.test': ['9.9.9.9'],
    });
    for (final entry in ['img-x.a.b.test', '*.a.test', 'www.stream.test']) {
      expect(
        () => RuleDocument.merge(('', '$orderedDns$entry = 192.0.2.5', null)),
        throwsFormatException,
      );
    }
    for (final selector in [
      '+.a.test',
      '.a.test',
      'other.test, *.a.test',
      'host-glob:9:w?w.a.test',
    ]) {
      expect(
        () => ProfileRuleOverrides.document(
          '${base}dns: {nameserver-policy: {"$selector": ["1.0.0.1"]}}',
          '[Host]\nwww.a.test = 192.0.2.5',
        ),
        throwsFormatException,
      );
    }
    expect(
      ProfileRuleOverrides.document(
        base,
        '${orderedDns}img-xx.a.test = 192.0.2.5',
      )['dns']['hosts'],
      {'img-xx.a.test': '192.0.2.5'},
    );
    expect(
      () => ProfileRuleOverrides.document(
        '${base}dns: {nameserver-policy: {"host-glob:65535:old.test": ["1.0.0.1"]}}',
        saved,
      ),
      throwsFormatException,
    );
  });
  test(
    'additive real-IP exclusions retain full-host semantics and prior filters',
    () {
      final preview = RuleDocument.merge((
        '',
        '${realIp}skip-proxy = localhost',
        null,
      ));
      expect(preview.omitted, ['general (other settings)']);
      final doc = ProfileRuleOverrides.document(
        '${base}dns: {fake-ip-filter: ["+.lan"]}',
        preview.text,
      );
      expect(doc['dns']['fake-ip-filter'], [
        '+.lan',
        'host-glob:api?.example.org',
        'host-glob:clock.example.org',
        'host-glob:*.push.example.org',
        'host-glob:_service._tcp.example.org',
      ]);
      expect(
        () => ProfileRuleOverrides.document(
          '${base}dns: {fake-ip-filter-mode: whitelist}',
          realIp,
        ),
        throwsFormatException,
      );
      for (final invalid in [
        '%INSERT% **.test',
        '%APPEND% -negative',
        'replacement.test',
      ]) {
        expect(
          () => RuleDocument.parse('[General]\nalways-real-ip = $invalid'),
          throwsFormatException,
        );
      }
    },
  );
  test('DNS and routing presets compose without removing base rules', () {
    for (final key in RuleDocument.dns.keys) {
      final text = ProfileRuleOverrides.compose((
        base,
        RuleDocument.preset(key),
      ));
      expect(jsonDecode(text)['dns']['nameserver'], [RuleDocument.dns[key]]);
      ConfigConverter.validateSubscription(text);
    }
    for (final name in RuleDocument.presets.keys) {
      final body = RuleDocument.preset(name);
      expect(ProfileRuleOverrides.providerNames(body), {'arcadia-$name'});
      ConfigConverter.validateSubscription(
        ProfileRuleOverrides.compose((base, body)),
      );
    }
  });
  test('QR wrappers decode once and never issue implicit requests', () async {
    const url = 'https://example.org/a+b.plugin?q=x%20y&n=1';
    for (final scheme in [
      'surge:///install-module?url=',
      'hako://install-module?url=',
      'loon://import?plugin=',
    ]) {
      expect(
        RuleResource.address('$scheme${Uri.encodeComponent(url)}').toString(),
        url,
      );
    }
    for (final url in [
      'http://example.org/a',
      'https://user@example.org',
      'https://example.org/a#x',
      'loon://import?plugin=http%3A%2F%2Fexample.org',
      'hako://install-module?url=https://x.test&url=b',
      'https://example.org/\nhttps://elsewhere.test',
    ]) {
      expect(() => RuleResource.address(url), throwsFormatException);
    }
    var calls = 0;
    final body = await RuleResource.fetch(
      Uri.parse(RuleResource.surge),
      clientFactory: () => MockClient((request) async {
        calls++;
        expect(request.url.path, '/data/modules.json');
        expect(request.followRedirects, isFalse);
        return http.Response(
          '[{"name":"Sample","slug":"one"},{"name":"Duplicate","rawUrl":"/m/one.sgmodule"}]',
          200,
        );
      }),
    );
    expect(RuleResource.parseIndex(body).single.uri.path, '/m/one.sgmodule');
    expect(calls, 1);
    const snapshot =
        '<html>\nconst SNAPSHOT = {"lists":[{"name":"module","url":"https://example.org/m"}],"qx":{"modules":[{"name":"rewrite","url":"https://example.org/r"}]}};\n</html>';
    expect(RuleResource.parseIndex(snapshot), hasLength(2));
    const extra = '''$snapshot
const SAMPLE_BASE='https://example.net';
const EXTRA_MODS=[
{name:'Third',desc:'literal only',url:SAMPLE_BASE+'/three.sgmodule'},
{name:'Unsupported expression',url:SAMPLE_BASE+'/a'+run()},
].map(x=>x);
''';
    expect(
      RuleResource.parseIndex(extra).last.uri.toString(),
      'https://example.net/three.sgmodule',
    );
  });
  test('Harmony picker reads rules through a temporary grant', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ProfileDocument.channel, (call) async {
      expect(call.method, 'pickRules');
      return ['rules.toml', utf8.encode('rules=["$rule"]')];
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(ProfileDocument.channel, null),
    );
    expect(
      RuleDocument.parse(
        (await ProfileDocument.pickRules(harmony: true))!,
      )['rules'],
      [rule],
    );
  });
  test(
    'extended node types, aliases and share links preserve transport options',
    () {
      final ready = SubscriptionContent.prepareForImport(extended);
      expect(ready.transportCheck, isNot(contains('node.test')));
      final wire = jsonDecode(
        ConfigConverter.convertClashYamlToJson(
          extended,
          requireCompleteRules: true,
        ),
      );
      final options = {
        for (final n in wire['outbounds']) n['tag']: jsonDecode(n['options']),
      };
      expect(options['wg']['ip'], '10.1.0.2/32');
      expect(options['wg']['ipv6'], '2001:db8::4/128');
      expect(options['wg']['amnezia-wg-option']['jc'], 1);
      expect(options['vpn']['ipv6-address'], 'link-local');
      expect(options['sh']['udp'], true);
      expect(options['h3']['quic'], true);
      expect(options['s1']['version'], '1');
      final links = jsonDecode(
        SubscriptionContent.prepare(shareLinks()),
      )['proxies'];
      expect(links.first['type'], 'sudoku');
      expect(links.last['password'], 'p@ss');
      expect(links.last['extra-headers'], {'x-foo': 'bar'});
      for (final invalid in [
        extended.replaceFirst('[h3]', '[h2]'),
        extended.replaceFirst('X-Test', 'Proxy-Authorization'),
        extended.replaceFirst('mtu: 1280', 'mtu: 1279'),
        extended.replaceFirst('protocol: tcp', 'protocol: udp'),
        extended.replaceFirst(
          'port: 51820',
          'port: 51820, reserved: [1, 2, 3]',
        ),
      ]) {
        expect(
          () => ConfigConverter.validateSubscription(invalid),
          throwsFormatException,
        );
      }
    },
  );
  test('HTTP rule quoting, scope and reject policies survive conversion', () {
    expect(
      RuleDocument.parse(
        '[Rule]\nUSER-AGENT,"x #1 // y",REJECT # comment',
      )['rules'],
      ['USER-AGENT,"x #1 // y",REJECT'],
    );
    final merged = ProfileRuleOverrides.compose((base, httpRoutes));
    final value = jsonDecode(
      ConfigConverter.convertClashYamlToJson(
        merged,
        requireCompleteRules: true,
      ),
    );
    final rows = value['rules'];
    expect(rows[0]['payload'], 'Demo?, (*');
    expect(rows[0]['reject_drop'], true);
    expect(rows[1]['payload'], r'^http://example\.org/(a|b),x$');
    expect(rows[1]['reject_tinygif'], true);
    expect(rows[1]['extended_matching'], true);
    expect(rows[2]['rules'][1]['extended_matching'], true);
    expect(rows[3]['pre_matching'], true);
    expect(rows[3]['reject_drop'], false);
    for (final line in [
      'USER-AGENT,"x,REJECT',
      'DOMAIN,x.test,REJECT-TINYGIF',
      'DOMAIN,x.test,DIRECT,pre-matching',
    ]) {
      expect(
        () => ConfigConverter.validateSubscription(
          ProfileRuleOverrides.compose((base, line)),
        ),
        throwsFormatException,
      );
    }
  });
  testWidgets(
    'a transformed copy is reviewed once and saved under a separate name',
    (tester) async {
      var calls = 0;
      (String, String)? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  saved = await showDialog<(String, String)>(
                    context: ctx,
                    builder: (_) => ProfileCopyDialog(
                      name: 'Example (WASM)',
                      transform: () async {
                        calls++;
                        return (
                          text: 'private',
                          summary: (
                            nodes: 1,
                            groups: 0,
                            rules: 2,
                            remote: 3,
                            dnsChanged: true,
                          ),
                        );
                      },
                    ),
                  );
                },
                child: const Text('Run'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Run'));
      await tester.pumpAndSettle();
      expect(find.textContaining('DNS changed'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(saved, isNull);
      await tester.enterText(find.byType(TextFormField), '   ');
      await tester.pump();
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.enterText(find.byType(TextFormField), ' New copy ');
      await tester.pump();
      await tester.tap(find.text('Save copy'));
      await tester.pumpAndSettle();
      expect(saved, ('New copy', 'private'));
      expect(calls, 1);
    },
  );
  test(
    'reviewed worker preserves the editable dialect, validates and cancels',
    () async {
      ProfileWorker worker() =>
          ProfileWorker.forTest(File(workerPath).absolute.path);
      Future<ProfilePreview> preview(Uint8List code, ProfileWorker process) =>
          ProfilePolicy.preview(
            source: base,
            overrides: rule,
            policy: code,
            reviewedWorker: process,
          );
      final result = await preview(_module(), worker());
      expect(result.summary.dnsChanged, isFalse);
      expect(jsonDecode(result.text)['rules'], [rule, 'MATCH,home']);
      expect(jsonDecode(result.text)['proxies'].single['name'], 'home');
      await expectLater(
        preview(utf8.encode('invalid module'), worker()),
        throwsFormatException,
      );
      final running = worker();
      final task = preview(
        _module('0a1002040041000b090003400c000b42000b'),
        running,
      );
      final terminated = expectLater(
        task.timeout(const Duration(seconds: 10)),
        throwsA(isA<StateError>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));
      running.cancel();
      await terminated;
      final clean = await preview(_module(), worker());
      expect(clean.summary.dnsChanged, isFalse);
    },
    skip: workerPath.isEmpty,
  );
  test('local WASM policy and native transport validation', () async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(File(native).absolute.path),
    );
    addTearDown(RustLib.dispose);
    const desktopTun =
        '''
$base
tun:
  enable: true
  mtu: 1400
  route-exclude-address: [192.0.2.1/32, '2001:db8::1/128']
''';
    final validTun = SubscriptionContent.prepareForImport(desktopTun);
    expect(await core.testConfig(configJson: validTun.routeCheck!), isTrue);
    final invalidTun = SubscriptionContent.prepareForImport(
      desktopTun.replaceFirst('192.0.2.1/32', '192.0.2.1/24'),
    );
    expect(
      await core
          .testConfig(configJson: invalidTun.routeCheck!)
          .onError((Object _, StackTrace _) => false),
      isFalse,
    );
    final policy = _module();
    expect(core.coreHeapBytes(), greaterThanOrEqualTo(BigInt.zero));
    final preview = await ProfilePolicy.preview(
      source: base,
      overrides: rule,
      policy: policy,
    );
    expect(preview.summary, (
      nodes: 1,
      groups: 0,
      rules: 2,
      remote: 0,
      dnsChanged: false,
    ));
    expect(jsonDecode(preview.text)['rules'], [rule, 'MATCH,home']);
    final version = await core.getVersion();
    if (version.contains('0.5.')) {
      const url = 'https://rules.test/x%2Fy?id=a+b&z=%20';
      final bundle = jsonEncode({
        'rewrite_remote': ['https://rules.test/rewrite,tag=Rewrite'],
        'filter_remote': [
          '$url,tag=Rules,force-policy=home,update-interval=900,require-devices=phone,tablet',
          'https://rules.test/disabled,enabled=false',
        ],
      });
      for (final source in [
        bundle,
        'quantumult-x:///add-resource?remote-resource=${Uri.encodeComponent(bundle)}',
        '[filter_remote]\n$url,tag=Rules,force-policy=home,update-interval=900,require-devices=phone,tablet\nhttps://rules.test/disabled,enabled=false\n[rewrite_remote]\nhttps://rules.test/rewrite,tag=Rewrite',
      ]) {
        final entries = await RuleResource.qxCatalog(source);
        expect(entries, hasLength(3));
        expect(entries.first.uri.toString(), url);
        final options = entries.first.qx!;
        expect(options.force, 'home');
        expect(options.interval, 900);
        expect(options.permits(null), isFalse);
        expect(options.permits('phone'), isTrue);
        expect(options.permits('tablet'), isTrue);
        expect(options.permits('other'), isFalse);
        expect(entries[1].qx!.permits(null), isFalse);
        expect(entries.last.qx!.rewrite, isTrue);
        expect(entries.last.qx!.permits(null), isFalse);
      }
      await expectLater(
        RuleResource.qxCatalog('[filter_remote]\n$url,opt-parser=true'),
        throwsFormatException,
      );
      final dynamicDns = ProfileRuleOverrides.compose((
        base,
        '[dns]\nserver=192.0.2.53\nserver=/lan.example/system',
      ));
      expect(
        await core.testConfig(
          configJson: ConfigConverter.convertClashYamlToJson(dynamicDns),
        ),
        isTrue,
      );
      final qx = ProfileRuleOverrides.compose((dnsBase, quantumultDns));
      expect(
        await core.testConfig(
          configJson: ConfigConverter.convertClashYamlToJson(
            qx,
            requireCompleteRules: true,
          ),
        ),
        isTrue,
      );
      final imported = ProfileRuleOverrides.compose((base, httpRoutes));
      final checks = SubscriptionContent.prepareForImport(imported);
      expect(await core.testConfig(configJson: checks.routeCheck!), isTrue);
      expect(
        await core.testConfig(
          configJson: ConfigConverter.convertClashYamlToJson(
            imported,
            requireCompleteRules: true,
          ),
        ),
        isTrue,
      );
      final withDns = ProfileRuleOverrides.compose((
        base,
        '$realIp$mappings$orderedDns',
      ));
      expect(
        await core.testConfig(
          configJson: ConfigConverter.convertClashYamlToJson(
            withDns,
            requireCompleteRules: true,
          ),
        ),
        isTrue,
      );
      for (final source in [extended, shareLinks()]) {
        final ready = SubscriptionContent.prepareForImport(source);
        expect(
          await core.testConfig(configJson: ready.transportCheck!),
          isTrue,
        );
        final wire = ConfigConverter.convertClashYamlToJson(
          ready.content,
          requireCompleteRules: true,
        );
        expect(await core.testConfig(configJson: wire), isTrue);
      }
    }
  }, skip: native.isEmpty);
}
