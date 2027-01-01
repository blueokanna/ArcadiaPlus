import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/rust/api.dart' as core;
import 'package:arcadiaplus/src/rust/calivene_generated.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/custom_node.dart';
import 'package:arcadiaplus/src/services/openvpn_import.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:calivene/calivene_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';

const _base = '''client
dev tun
remote edge.example
remote 2001:db8::17 443 tcp-client
proto udp
rport 1195
auth-user-pass
remote-cert-tls server
auth-nocache
''';
const _client = '''$_base<auth-user-pass>
sample
fixture-pass
</auth-user-pass>
''';
const _id = '186d9288-78d7-48a7-9415-49aca63c5cc6';
const _server = {'server': 'vpn.example', 'port': '1194', 'name': 'test'};

String _compose(
  NodeKind kind, {
  String transport = 'tcp',
  bool tls = true,
  bool vision = false,
  Map<String, String> extra = const {},
}) => CustomNode.compose(
  kind,
  {
    ..._server,
    if (kind.uuid) 'uuid': _id,
    if (kind.account) 'username': 'sample',
    if (kind.hasPassword) 'password': 'fixture-pass',
    if (kind == NodeKind.wireguard) ...{
      'private-key': base64Encode(List.filled(32, 1)),
      'public-key': base64Encode(List.filled(32, 2)),
      'ip': '10.0.0.2/32',
    },
    if (kind == NodeKind.ss) 'cipher': CustomNode.methods.first,
    ...extra,
  },
  tls: tls,
  network: transport,
  vision: vision,
  fingerprint: 'chrome',
);

Iterable<Map> _nodes(String content) =>
    (jsonDecode(content)['proxies'] as List).cast<Map>();

void main() {
  test('client files and base64 providers preserve every remote and apply defaults even when declared last', () {
    for (final input in [
      _client,
      _client.replaceAll('\n', '\r\n'),
      base64.encode(utf8.encode(_client)),
    ]) {
      final profile = SubscriptionContent.prepareForImport(input);
      final nodes = _nodes(profile.content);
      expect(nodes.map((n) => (n['proto'], n['port'])), [
        ('udp', 1195),
        ('tcp', 443),
      ]);
      expect(nodes.last['server'], '2001:db8::17');
      expect(nodes.first['password'] == 'fixture-pass', isTrue);
      expect(profile.transportCheck, isNot(contains('fixture-pass')));
      expect(profile.routeCheck, isNot(contains('fixture-pass')));
      expect(profile.vpnCheck, isNotNull);
      final config = jsonDecode(
        ConfigConverter.convertClashYamlToJson(
          profile.content,
          requireCompleteRules: true,
        ),
      );
      final imported = (config['outbounds'] as List).where(
        (item) => item['outbound_type'] == 'openvpn',
      );
      expect(imported.map((item) => jsonDecode(item['options'])['proto']), [
        'udp',
        'tcp',
      ]);
      expect(
        jsonDecode(profile.content)['proxy-groups'].single['proxies'],
        nodes.map((node) => node['name']),
      );
    }
  });

  test('interactive login has no implicit fallback and binds only to the current text', () {
    expect(
      () => SubscriptionContent.prepareForImport(_base),
      throwsA(isA<OpenVpnLoginRequired>()),
    );
    final filled = SubscriptionContent.withOpenVpnLogin((
      _base,
      ('test', 'fixture-pass'),
    ));
    expect(
      _nodes(SubscriptionContent.prepare(filled)).first['username'],
      'test',
    );
    expect(
      () => SubscriptionContent.withOpenVpnLogin((
        'not a profile',
        ('test', 'fixture-pass'),
      )),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.withOpenVpnLogin((_base, ('test', ''))),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.withOpenVpnLogin((_base, ('test', 'x\ny'))),
      throwsFormatException,
    );
  });

  test('inline data stays local and options cannot run code, read files or drop verification', () {
    final key =
        '-----BEGIN OpenVPN Static key V1-----\n${'ab' * 256}\n-----END OpenVPN Static key V1-----';
    final auth =
        '${_client}auth SHA256\ntls-auth [inline] 1\n<tls-auth>\n$key\n</tls-auth>\n';
    final prepared = SubscriptionContent.prepareForImport(auth);
    final node = _nodes(prepared.content).first;
    expect(node['key-direction'], '1');
    expect(node['auth'], 'SHA256');
    expect(node['tls-auth'].trim() == key, isTrue);
    expect(prepared.transportCheck, isNot(contains('ab' * 128)));
    for (final bad in [
      'ca other.pem',
      'auth-user-pass pass.txt',
      'script-security 2',
      'up command',
      'plugin test',
      'config path',
      'management 127.0.0.1 5555',
      'key-direction 1',
      'remote broken 0',
      'proto tcp',
      'proto-force tcp',
      'compress lzo',
      'cipher BF-CBC',
      '<ca>\nfile\n</ca>',
      '<key>\nfile',
      '<tls-crypt>\nfile\n</tls-crypt>',
      'remote-cert-tls client',
      'verify-x509-name example name-prefix',
    ]) {
      expect(
        () => SubscriptionContent.prepare('$_client$bad\n'),
        throwsFormatException,
        reason: bad,
      );
    }
    expect(
      () => OpenVpnImport.convert('$_base\nplugin private-value\n'),
      throwsA(
        isA<OpenVpnOptionError>().having(
          (e) => e.toString().contains('private-value'),
          'does not quote arguments',
          false,
        ),
      ),
    );
    expect(
      () => SubscriptionContent.prepare('$auth\nkey-direction 0'),
      throwsFormatException,
    );
    expect(
      () => SubscriptionContent.prepare(
        _client.replaceAll('remote edge.example', 'remote edge.example 65536'),
      ),
      throwsFormatException,
    );
  });

  test('SOCKS panel URI dialects preserve encoded delimiters', () {
    for (final raw in [
      'socks5://u:p%40ss%3A%2B@edge.example:1080',
      'socks://${base64.encode(utf8.encode('u:p@ss:+'))}@edge.example:1080',
      'socks://${base64.encode(utf8.encode('u:p@ss:+@edge.example:1080'))}',
    ]) {
      final proxy = _nodes(SubscriptionContent.prepare(raw)).single;
      expect(proxy['type'], 'socks5');
      expect(proxy['username'], 'u');
      expect(proxy['password'] == 'p@ss:+', isTrue);
    }
    for (final bad in [
      'socks://@edge.example:1',
      'socks://invalid@edge.example:1080',
      'socks5://example:1080?tls=1',
    ]) {
      expect(() => SubscriptionContent.prepare(bad), throwsFormatException);
    }
  });

  test(
    'the editor creates private selectors and keeps batch labels unique',
    () {
      for (final kind in NodeKind.values) {
        final doc = jsonDecode(SubscriptionContent.prepare(_compose(kind)));
        expect(doc['proxies'], hasLength(1), reason: kind.label);
        expect(doc['proxy-groups'].single['proxies'], ['test']);
        expect(doc['rules'], ['MATCH,Proxy']);
      }
      const item = '{name: A, type: socks5, server: edge.example, port: 1080}';
      final nodes = SubscriptionContent.customNodes(
        'proxies: [$item, $item]',
        'fixture',
      );
      expect(_nodes(nodes).map((p) => p['name']), ['A', 'A (2)']);
      expect(
        _nodes(SubscriptionContent.prepare('- $item\n- $item')),
        hasLength(2),
      );
      expect(
        () => SubscriptionContent.customNodes(
          'proxies: [$item]\nrules: [MATCH,DIRECT]',
          'fixture',
        ),
        throwsFormatException,
      );
      expect(
        () => _compose(NodeKind.vless, vision: true, transport: 'ws'),
        throwsFormatException,
      );
      expect(
        () => _compose(NodeKind.trojan, tls: false),
        throwsFormatException,
      );
      expect(
        () => _compose(NodeKind.openvpn, extra: {'username': ''}),
        throwsFormatException,
      );
      expect(
        () => _compose(NodeKind.vless, extra: {'uuid': 'invalid'}),
        throwsFormatException,
      );
      expect(
        () => _compose(NodeKind.http, extra: {'port': '65536'}),
        throwsFormatException,
      );
    },
  );

  const library = String.fromEnvironment('RULESET_NATIVE_LIBRARY');
  test(
    'every manual protocol and OpenVPN use the linked engine offline',
    () async {
      await RustLib.init(
        externalLibrary: ExternalLibrary.open(File(library).absolute.path),
      );
      addTearDown(RustLib.dispose);
      for (final content in [
        _client,
        for (final kind in NodeKind.values) _compose(kind),
        _compose(NodeKind.vless, vision: true),
        _compose(NodeKind.vless, transport: 'ws'),
        _compose(NodeKind.vless, transport: 'grpc', extra: {'path': 'echo'}),
      ]) {
        final prepared = SubscriptionContent.prepareForImport(content);
        final config = ConfigConverter.convertClashYamlToJson(
          prepared.content,
          requireCompleteRules: true,
        );
        final type = _nodes(prepared.content).first['type'];
        if (prepared.vpnCheck case final String offline) {
          expect(await core.testConfig(configJson: offline), isTrue);
        }
        if (prepared.transportCheck case final String probe) {
          expect(
            await core.testConfig(configJson: probe),
            isTrue,
            reason: 'probe $type',
          );
        }
        expect(await core.testConfig(configJson: config), isTrue, reason: type);
      }
    },
    skip: library.isEmpty,
  );
}
