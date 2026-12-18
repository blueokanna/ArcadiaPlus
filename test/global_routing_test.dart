import 'dart:convert';

import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

const profile = '''
proxies:
  - {name: node, type: socks5, server: 127.0.0.1, port: 1080}
proxy-groups:
  - {name: Domestic, type: select, proxies: [DIRECT]}
rules:
  - DOMAIN-SUFFIX,bilibili.com,Domestic
  - MATCH,node
''';

Map<String, dynamic> convert(String yaml) => jsonDecode(
  ConfigConverter.convertClashYamlToJson(yaml, requireCompleteRules: true),
) as Map<String, dynamic>;

List<dynamic> globalMembers(Map<String, dynamic> config) {
  final group = (config['outbounds'] as List).singleWhere(
    (item) => item['tag'] == 'GLOBAL',
  );
  return (jsonDecode(group['options'] as String) as Map)['outbounds'] as List;
}

void main() {
  test('domain filter rules precede profile rules and mode fallbacks', () {
    final filter = DomainFilterSettings(
      enabled: true,
      patterns: [' Example.com. ', '*.Ads.Example', 'example.com'],
    );
    for (final (mode, fallback) in [
      ('rule', 'Domestic'),
      ('direct', 'DIRECT'),
      ('global', 'GLOBAL'),
    ]) {
      final config = jsonDecode(
        ConfigConverter.convertClashYamlToJson(
          profile,
          generalSettings: GeneralSettings(mode: mode),
          domainFilter: filter,
          requireCompleteRules: true,
        ),
      ) as Map;
      final rules = config['rules'] as List;
      expect(config['general']['mode'], 'rule');
      expect(
        rules
            .take(3)
            .map(
              (rule) => (rule['rule_type'], rule['payload'], rule['outbound']),
            ),
        [
          ('domain', 'example.com', 'REJECT'),
          ('domain_suffix', 'ads.example', 'REJECT'),
          mode == 'rule'
              ? ('domain_suffix', 'bilibili.com', fallback)
              : ('match', '', fallback),
        ],
      );
      expect(rules.last['outbound'], 'node');
    }
  });

  test('disabled or empty filtering preserves native modes and routes', () {
    final settings = GeneralSettings(mode: 'global');
    final original = ConfigConverter.convertClashYamlToJson(
      profile,
      generalSettings: settings,
    );
    for (final filter in [
      DomainFilterSettings(enabled: false, patterns: ['example.com']),
      DomainFilterSettings(enabled: true, patterns: []),
    ]) {
      expect(
        ConfigConverter.convertClashYamlToJson(
          profile,
          generalSettings: settings,
          domainFilter: filter,
        ),
        original,
      );
    }
  });

  test('domain filter validates hostnames before serializing rules', () {
    for (final pattern in [
      'https://example.com',
      'example.com:80',
      'example.com/a',
      'example.com,REJECT',
      '127.0.0.1',
      '*.192.168.0.0',
      '::1',
      '192.168.0.0/16',
      '*',
      '*example.com',
      'bad..example',
      '-bad.example',
      'bad-.example',
      'bad_name.example',
    ]) {
      expect(
        () => DomainFilterSettings.normalize(pattern),
        throwsFormatException,
        reason: pattern,
      );
    }
    expect(
      DomainFilterSettings.normalize(' *.XN--BCHER-KVA.example. '),
      '*.xn--bcher-kva.example',
    );
  });

  test(
    'global selector exposes usable nodes without changing domestic rules',
    () {
      final config = convert(profile);
      expect(globalMembers(config), ['node']);
      expect(config['rules'][0]['outbound'], 'Domestic');
      expect(config['rules'][1]['outbound'], 'node');
      final groups = ConfigConverter.parseClashConfig(profile).proxyGroups;
      expect(groups.last.name, 'GLOBAL');
      expect(groups.last.proxies, globalMembers(config));
    },
  );

  test('explicit GLOBAL selection remains authoritative', () {
    final yaml = profile
        .replaceFirst('name: Domestic', 'name: GLOBAL')
        .replaceFirst('bilibili.com,Domestic', 'bilibili.com,GLOBAL');
    expect(globalMembers(convert(yaml)), ['DIRECT']);
    expect(ConfigConverter.parseClashConfig(yaml).proxyGroups, hasLength(1));
  });

  test('global without any usable proxy fails closed', () {
    expect(globalMembers(convert('rules: ["MATCH,DIRECT"]')), ['REJECT']);
  });

  test('runtime refuses a group emptied by unsupported node filtering', () {
    final yaml = profile
        .replaceFirst('type: socks5', 'type: unsupported')
        .replaceFirst('proxies: [DIRECT]', 'proxies: [node]');
    expect(
      () => convert(yaml),
      throwsA(
        predicate(
          (Object error) => error.toString().contains('no usable members'),
        ),
      ),
    );
  });

  test('reserved and colliding outbound names are rejected', () {
    for (final name in ['DIRECT', 'REJECT', 'GLOBAL', 'Domestic']) {
      expect(
        () => convert(profile.replaceFirst('name: node', 'name: $name')),
        throwsException,
      );
    }
  });

  test('reject malformed groups and partial routes before installing them', () {
    for (final replacement in [
      'proxies: [node, 1]',
      'proxies: [node, false]',
      'proxies: [missing, DIRECT]',
      'proxies: [DIRECT], use: [remote]',
      'proxies: [node, missing], type: relay',
    ]) {
      final yaml = profile.replaceFirst(
        'type: select, proxies: [DIRECT]',
        replacement,
      );
      expect(() => convert(yaml), throwsException, reason: replacement);
      expect(
        () => ConfigConverter.validateSubscription(yaml),
        throwsFormatException,
      );
    }
  });

  test('reject duplicate option keys after YAML key conversion and invalid endpoints', () {
    for (final replacement in [
      'port: 0',
      'port: 65536',
      'port: 1080, 1: a, "1": b',
    ]) {
      final yaml = profile.replaceFirst('port: 1080', replacement);
      expect(() => convert(yaml), throwsException, reason: replacement);
      expect(() => ConfigConverter.parseProxyConfig(yaml), throwsException);
    }
  });

  test('only implicit rules may select the next supported node', () {
    const nodes = '''
proxies:
  - {name: skipped, type: hysteria, server: localhost, port: 8443}
  - {name: usable, type: http, server: localhost, port: 8080}
''';
    expect(convert(nodes)['rules'].last['outbound'], 'usable');
    expect(() => convert('${nodes}rules: ["MATCH,skipped"]'), throwsException);
    expect(
      () => convert(
        '${nodes}rules: ["AND,((NETWORK,tcp),(NOT,((RULE-SET,missing)))),usable"]',
      ),
      throwsException,
    );
  });
}
