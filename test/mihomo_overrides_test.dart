import 'dart:convert';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/profile_format.dart';
import 'package:arcadiaplus/src/services/subscription_content.dart';
import 'package:flutter_test/flutter_test.dart';

String _profile(List<String> edits, {Map<String, dynamic> fixed = const {}}) =>
    jsonEncode({
      'proxy-providers': {
        'source': {
          'type': 'inline',
          'filter': '^tag',
          'override': {
            'proxy-name': [
              {'pattern': '^tag-(.*)', 'target': r'$1'},
            ],
            'additional-prefix': 'region-',
            'udp': false,
            ...fixed,
            'override-expr': edits,
          },
          'payload': [
            for (final (name, port) in [('A', 443), ('B', 8443)])
              {
                'type': 'http',
                'name': 'tag-$name',
                'server': 'edge.example',
                'port': port,
              },
          ],
        },
      },
      'proxy-groups': [
        {
          'name': 'Pool',
          'type': 'select',
          'use': ['source'],
        },
      ],
      'rules': ['MATCH,Pool'],
    });

void main() {
  test(
    'static and provider socket defaults share the same engine semantics',
    () {
      String source(String options) =>
          '''proxies:
  - {name: node, type: http, server: edge.example, port: 443, $options}
rules: ['MATCH,node']
''';
      final text = source(
        "tfo: false, mptcp: false, ip-version: dual, routing-mark: 0, "
        "interface-name: '', name-cert-verify: '', dialer-proxy: ''",
      );
      expect(SubscriptionContent.prepare(text), text);
      expect(
        ConfigConverter.parseClashConfig(text).proxies.single.options,
        isEmpty,
      );
      final runtime = ConfigConverter.convertClashYaml(text);
      final entry = (runtime['outbounds'] as List).singleWhere(
        (n) => n['tag'] == 'node',
      );
      expect(jsonDecode(entry['options']), isEmpty);
      for (final setting in [
        'tfo: true',
        'mptcp: true',
        'ip-version: ipv4',
        'routing-mark: 4',
        'interface-name: eth1',
        'name-cert-verify: cover.example',
      ]) {
        expect(
          () => SubscriptionContent.prepare(source(setting)),
          throwsFormatException,
        );
        expect(
          () => ConfigConverter.convertClashYaml(source(setting)),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'provider replacements follow regexp2 numbering and substitution tokens',
    () {
      List<String> renamed(String pattern, String target) {
        final source = _profile(
          [],
          fixed: {
            'additional-prefix': '',
            'proxy-name': [
              {'pattern': pattern, 'target': target},
            ],
          },
        );
        return ConfigConverter.parseProxyConfig(source)
            .proxyGroups
            .first
            .proxies;
      }

      // Checked against a loopback-only Mihomo v1.19.36 inline provider.
      expect(renamed('(?<one>t)(a)(g)', r'${one}-$1-$2-$3-$+-${foo}-$99'), [
        r't-a-g-t-t-${foo}-$99-A',
        r't-a-g-t-t-${foo}-$99-B',
      ]);
      expect(renamed('(ag)', r"[$`][$&][$'][$+][$_][$$]"), [
        r't[t][ag][-A][ag][tag-A][$]-A',
        r't[t][ag][-B][ag][tag-B][$]-B',
      ]);
      expect(renamed('(?<_>ag)', r'${_}'), ['tag-A', 'tag-B']);
      expect(renamed('(?<=t)(?:a)(g)', r'${1}'), ['tg-A', 'tg-B']);
      expect(() => renamed('.', r'$_' * 32), throwsFormatException);
      expect(() => renamed('a', '(a)' * 200), throwsFormatException);
    },
  );

  test('port filters compare both quoted and numeric ports as text', () {
    final text = _profile([
      '(select(.port == "443") | .name) = "matched"',
      '(select(.port == 8443) | .name) = "also-matched"',
    ]).replaceFirst('"port":8443', '"port":"8443"');
    expect(ConfigConverter.parseProxyConfig(text).proxyGroups.first.proxies, [
      'matched',
      'also-matched',
    ]);
  });

  test(
    'provider edits follow renames and fixed flags before resolving groups',
    () {
      final profile = _profile(
        [
          '.name = "edge-" + .name',
          '.name = .name + "-end"',
          '(select(.port == 443) | .tls) = true',
          '(select(.name == "edge-region-A-end") | .skip-cert-verify) = true',
          'del(.udp)',
          '.name += "!"',
        ],
        fixed: {
          'tfo': false,
          'mptcp': false,
          'routing-mark': 0,
          'interface-name': '',
          'ip-version': 'dual',
        },
      );
      final prepared = SubscriptionContent.prepareForImport(profile);
      expect(SubscriptionContent.prepare(profile), profile);
      expect(prepared.unverifiedNodes, 1);
      final doc = ProfileFormat.document(profile);
      final nodes = doc['proxies'] as List;
      expect(nodes.first['tls'], isTrue);
      expect(nodes.last.containsKey('tls'), isFalse);
      for (final node in nodes) {
        for (final key in [
          'tfo',
          'mptcp',
          'routing-mark',
          'ip-version',
          'interface-name',
          'udp',
          'override-expr',
        ]) {
          expect(node.containsKey(key), isFalse);
        }
      }
      expect(
        ConfigConverter.parseProxyConfig(profile).proxyGroups.first.proxies,
        ['edge-region-A-end!', 'edge-region-B-end!'],
      );
    },
  );

  test('nested option assignments preserve siblings and can be deleted', () {
    final profile = _profile([
      '.ws-opts.path = "/socket"',
      '.ws-opts.headers.Host = "gateway.example"',
      'del(.ws-opts.path)',
      'del(.plugin-opts.host)',
    ]);
    final node = ProfileFormat.document(profile)['proxies'].first;
    expect(node['ws-opts'], {
      'headers': {'Host': 'gateway.example'},
    });
    expect(node.containsKey('plugin-opts'), isFalse);
  });

  test(
    'invalid, unbounded or lossy provider edits reject the whole document',
    () {
      for (final edits in [
        ['.name = .password'],
        ['.name = "same"'],
        ['.name += "${'x' * 512}"'],
        ['.name = "\\(.password)"'],
        ['.type = "direct"'],
        ['del(.name)'],
        ['.tls = "yes"'],
        ['.tls = false | .skip-cert-verify = true'],
        ['(select(.port == 1234) | .name) = .password'],
        ['.interface-name = "eth0"'],
        ['.routing-mark = 80'],
        ['.tfo = true'],
        ['.name-cert-verify = "alternate.example"'],
        List.filled(33, 'del(.udp)'),
        ['.name = "unterminated'],
      ]) {
        expect(
          () => ProfileFormat.document(_profile(edits)),
          throwsFormatException,
          reason: edits.first,
        );
      }
      expect(
        () => ProfileFormat.document(_profile([], fixed: {'udp': 'yes'})),
        throwsFormatException,
      );
    },
  );
}
