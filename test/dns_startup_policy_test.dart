import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/encrypted_dns_policy.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';

import 'dart:convert';

void main() {
  test('IPv6 proxy pins stay separate from client DNS and DNS overrides', () {
    const profile = '''
dns:
  ipv6: true
  use-hosts: false
  proxy-server-hosts:
    edge.example: '2001:db8::7'
    backup.example: '192.0.2.3'
''';
    for (final key in ['proxy-server-hosts', 'proxy_server_hosts']) {
      final dns = ConfigConverter.effectiveDns(
        profile.replaceFirst('proxy-server-hosts', key),
        DnsSettings(requireEncryptedDns: true),
      );
      expect(dns['proxy_server_hosts'], {
        'edge.example': '2001:db8::7',
        'backup.example': '192.0.2.3',
      });
      expect(dns.containsKey('hosts'), isFalse);
    }
    final overridden = ConfigConverter.effectiveDns(
      profile,
      DnsSettings(overrideDns: true),
    );
    expect(overridden.containsKey('proxy_server_hosts'), isFalse);
    for (final invalid in [
      '$profile  proxy_server_hosts: {}',
      '$profile    EDGE.example.: "192.0.2.7"',
      profile.replaceFirst('2001:db8::7', 'edge.example'),
      profile.replaceFirst('2001:db8::7', 'fe80::1%3'),
      profile.replaceFirst("'2001:db8::7'", "['2001:db8::7', '192.0.2.4']"),
    ]) {
      expect(
        () => ConfigConverter.effectiveDns(invalid, DnsSettings()),
        throwsFormatException,
      );
    }
  });

  test(
    'DoH group tags stay separate from TLS and grouped DNS rules survive',
    () {
      const profile = '''
proxy-groups: [{name: 出口, type: select, proxies: [DIRECT]}]
rule-providers:
  ads: {type: file, behavior: domain, path: ads.txt}
  extra: {type: file, behavior: domain, path: extra.txt}
dns:
  respect-rules: true
  nameserver: ['https://dns.google/dns-query#出口', 'https://dns.cloudflare.com/dns-query#出口']
  default-nameserver: [223.5.5.5]
  proxy-server-nameserver: [https://dns.alidns.com/dns-query]
  direct-nameserver: [https://doh.pub/dns-query]
  nameserver-policy:
    rule-set:ads,extra: rcode://success
rules: ['MATCH,出口']
''';
      for (final strict in [false, true]) {
        final settings = DnsSettings(requireEncryptedDns: strict);
        for (final invalid in [
          profile.replaceAll('#出口', '#missing'),
          profile.replaceAll('#出口', ''),
          profile.replaceFirst('dns.google', 'custom.example'),
          profile.replaceFirst(
            'respect-rules: true',
            'respect-rules: true\n  fallback: [1.1.1.1]',
          ),
        ]) {
          expect(
            () => ConfigConverter.effectiveDns(invalid, settings),
            throwsFormatException,
          );
        }
        final ascii = ConfigConverter.effectiveDns(
          profile
              .replaceAll('出口', 'Proxy')
              .replaceFirst('respect-rules: true', ''),
          settings,
        );
        expect(
          ascii['nameservers'].first,
          'https://8.8.8.8/dns-query#proxy=Proxy',
        );
        final dns = ConfigConverter.effectiveDns(profile, settings);
        if (strict) {
          final noBootstrap = profile.replaceFirst(
            'default-nameserver: [223.5.5.5]',
            '',
          );
          expect(
            ConfigConverter.effectiveDns(
              noBootstrap,
              settings,
            )['default_nameserver'],
            [EncryptedDnsPolicy.aliDnsHttps],
          );
          expect(
            () => ConfigConverter.effectiveDns(
              noBootstrap.replaceFirst('dns.alidns.com', 'node-dns.example'),
              settings,
            ),
            throwsFormatException,
          );
        }
        expect(dns['nameservers'], [
          'https://8.8.8.8/dns-query#proxy=出口',
          'https://1.1.1.1/dns-query#proxy=出口',
        ]);
        expect(dns['proxy_server_nameserver'], [
          EncryptedDnsPolicy.aliDnsHttps,
        ]);
        expect(dns['direct_nameserver'], ['tls://1.12.12.12#dot.pub']);
        expect(dns['nameserver_policy'], {
          'rule-set:ads,rule-set:extra': ['rcode://success'],
        });
        expect(dns['fake_ip_filter'], ['rule-set:ads', 'rule-set:extra']);
        expect(
          () => ConfigConverter.effectiveDns(
            profile.replaceFirst('#出口', '#不存在'),
            settings,
          ),
          throwsFormatException,
        );
        expect(
          () => ConfigConverter.effectiveDns(
            profile.replaceFirst('proxy-server-nameserver', 'unused'),
            settings,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => ConfigConverter.effectiveDns(
          profile.replaceFirst('https://doh.pub/dns-query', '192.0.2.2'),
          DnsSettings(requireEncryptedDns: true),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'default profile DNS policies match runtime with and without overrides',
    () {
      const nodes =
          'proxies: [{name: edge, type: http, server: 192.0.2.2, port: 443}]';
      const rules = "rules: ['MATCH,DIRECT']";
      for (final (profile, defaults) in [
        ('_defaultCnProvider: local\n$rules', false),
        (nodes, true),
        ('$nodes\n$rules', false),
        ('$nodes\n$rules\n_arcadia_inherit_default_routing: true', true),
      ]) {
        for (final override in [false, true]) {
          final settings = DnsSettings(
            requireEncryptedDns: true,
            overrideDns: override,
          );
          final dns = ConfigConverter.effectiveDns(profile, settings);
          final engine = ConfigConverter.convertClashYamlToJson(
            profile,
            dnsSettings: settings,
            requireCompleteRules: true,
          );
          expect(dns, jsonDecode(engine)['dns']);
          expect(
            dns['nameserver_policy'],
            defaults && !override ? isNotEmpty : isEmpty,
          );
        }
      }
    },
  );

  test(
    'dashboard DNS and engine conversion agree on split policies and aliases',
    () {
      const profile = '''
upstream: &public [https://223.5.5.5/dns-query]
dns:
  nameserver: *public
  nameserver-policy:
    '+.internal.example': *public
  hosts: {local.example: 192.0.2.1}
proxies:
  - {name: proxy, type: http, server: 192.0.2.20, port: 3128, username: alice, password: secret}
rules: ['MATCH,DIRECT']
''';
      for (final override in [false, true]) {
        final settings = DnsSettings(
          overrideDns: override,
          requireEncryptedDns: true,
          nameservers: ['https://1.1.1.1/dns-query'],
        );
        final dns = ConfigConverter.effectiveDns(profile, settings);
        final full = ConfigConverter.convertClashYamlToJson(
          profile,
          dnsSettings: settings,
          requireCompleteRules: true,
        );
        expect(dns, jsonDecode(full)['dns']);
        expect(jsonEncode(dns), isNot(contains('secret')));
        expect(
          () => ConfigConverter.effectiveDns('[]', settings),
          throwsFormatException,
        );
        expect(
          () => ConfigConverter.effectiveDns('dns: {1: x, "1": y}', settings),
          throwsFormatException,
        );
      }
    },
  );

  test('preferred encryption preserves private routes and local recursion', () {
    final dns =
        jsonDecode(
              ConfigConverter.convertClashYamlToJson(
                '''
dns:
  nameserver: [119.29.29.29, 223.5.5.5]
  default-nameserver: [114.114.114.114]
  nameserver-policy:
    '+.private.example': tcp://private.example:8080
rules: ['MATCH,DIRECT']
''',
                dnsSettings: DnsSettings(),
                recursiveDnsAddress: '127.0.0.1:5353',
                requireCompleteRules: true,
              ),
            )['dns']
            as Map;
    expect(dns['nameservers'], [
      '127.0.0.1:5353',
      'tls://1.12.12.12#dot.pub',
      'https://223.5.5.5/dns-query',
    ]);
    expect(dns['default_nameserver'], ['114.114.114.114']);
    expect(dns['nameserver_policy']['+.private.example'], [
      'tcp://private.example:8080',
    ]);
  });

  test(
    'preference and strict switches persist distinct privacy choices',
    () async {
      final writes = <DnsSettings>[];
      final provider = DnsSettingsProvider(
        read: () async => DnsSettings(useRecursiveResolver: true),
        write: (settings) async => writes.add(settings),
      );
      addTearDown(provider.dispose);
      await provider.setPreferEncryptedDns(true);
      expect(provider.useRecursiveResolver, true);
      expect(provider.requireEncryptedDns, false);
      await provider.setRequireEncryptedDns(true);
      expect(provider.requireEncryptedDns, true);
      expect(provider.useRecursiveResolver, false);
      await provider.setRequireEncryptedDns(false);
      expect(provider.preferEncryptedDns, true);
      expect(provider.useRecursiveResolver, false);
      final restored = DnsSettings.fromJson(writes.last.toJson());
      expect(restored.preferEncryptedDns, true);
      expect(restored.requireEncryptedDns, false);
    },
  );
  test(
    'missing DNS options inherit defaults and explicit opt-outs survive',
    () {
      for (final settings in [DnsSettings(), DnsSettings.fromJson({})]) {
        expect(settings.preferEncryptedDns, isTrue);
        expect(settings.useRecursiveResolver, isTrue);
        expect(settings.requireEncryptedDns, isFalse);
      }
      final optOut = DnsSettings.fromJson({
        'preferEncryptedDns': false,
        'useRecursiveResolver': false,
      });
      final saved = DnsSettings.fromJson(optOut.toJson());
      expect(saved.preferEncryptedDns, isFalse);
      expect(saved.useRecursiveResolver, isFalse);
      final strict = DnsSettings.fromJson({'requireEncryptedDns': true});
      expect(strict.useRecursiveResolver, isFalse);
      expect(strict.preferEncryptedDns, isTrue);
      final config = ConfigConverter.convertClashYamlToJson(
        'dns: {nameserver: [223.5.5.5]}\nrules: ["MATCH,DIRECT"]',
        dnsSettings: saved,
        recursiveDnsAddress: '127.0.0.1:5353',
      );
      expect(jsonDecode(config)['dns']['nameservers'], ['223.5.5.5']);
    },
  );

  test('fresh and legacy preferences honor subscriptions; explicit protection survives', () {
    expect(DnsSettings().requireEncryptedDns, false);
    expect(DnsSettings().dnsMode, 'fake-ip');
    expect(DnsSettings.fromJson({}).requireEncryptedDns, false);
    expect(DnsSettings.fromJson({}).dnsMode, 'fake-ip');
    expect(DnsSettings.fromJson({'dnsMode': 'normal'}).dnsMode, 'normal');
    for (final selected in [true, false]) {
      expect(
        DnsSettings.fromJson(
          DnsSettings(requireEncryptedDns: selected).toJson(),
        ).requireEncryptedDns,
        selected,
      );
    }
    expect(DnsSettings.fromJson({'dnsMode': 'fake-ip'}).dnsMode, 'fake-ip');
  });

  test(
    'public DNSPod upgrades primary and bootstrap with a verified TLS identity',
    () {
      final dns = EncryptedDnsPolicy.apply({
        'nameservers': ['119.29.29.29'],
        'default_nameserver': ['119.29.29.29'],
        'nameserver_policy': <String, List<String>>{},
      });
      expect(dns['nameservers'], ['tls://1.12.12.12#dot.pub']);
      expect(dns['default_nameserver'], dns['nameservers']);
    },
  );

  test(
    'preflight accepts closed subscription policies and redacts credentials',
    () {
      const profile = '''
dns:
  nameserver: [119.29.29.29]
  default-nameserver: [114.114.114.114]
  nameserver-policy:
    '+.private.example': tcp://private.example:8080
    '+.auth.example': tcp://user:secret@private.example:53
''';
      final strict = DnsSettings(requireEncryptedDns: true);
      ConfigConverter.validateDns(profile, strict);
      final warnings = <String>[];
      final effective = ConfigConverter.convertClashYamlToJson(
        '$profile\nrules: ["MATCH,DIRECT"]',
        dnsSettings: strict,
        requireCompleteRules: true,
        onWarning: warnings.add,
      );
      expect(
        '${jsonDecode(effective)['dns']}$warnings',
        isNot(contains('secret')),
      );
      expect(warnings.join(), contains('nameserver-policy'));
      expect(warnings.join(), contains('default-nameserver'));
      expect(
        () => ConfigConverter.validateDns(
          profile.replaceFirst(
            '119.29.29.29',
            'tcp://user:secret@private.example:8080',
          ),
          strict,
        ),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('nameservers') &&
                !e.toString().contains('secret'),
          ),
        ),
      );
      ConfigConverter.validateDns(profile, DnsSettings());
    },
  );
}
