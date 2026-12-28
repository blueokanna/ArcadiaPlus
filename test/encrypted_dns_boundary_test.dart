import 'dart:convert';

import 'package:arcadiaplus/src/providers/dns_settings_provider.dart';
import 'package:arcadiaplus/src/services/config_converter.dart';
import 'package:arcadiaplus/src/services/encrypted_dns_policy.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('known secondary DNS addresses upgrade without changing roles', () {
    final warnings = <String>[];
    final config = EncryptedDnsPolicy.apply(
      {
        'nameservers': ['udp://1.0.0.1:53'],
        'default_nameserver': ['8.8.4.4'],
        'nameserver_policy': {
          'a.example': ['tcp://[2606:4700:4700::1001]:53'],
        },
      },
      strict: false,
      onWarning: warnings.add,
    );
    expect(warnings, isEmpty);
    expect(config['nameservers'], ['https://1.0.0.1/dns-query']);
    expect(config['default_nameserver'], ['https://8.8.4.4/dns-query']);
    expect(config['nameserver_policy']['a.example'], [
      'https://[2606:4700:4700::1001]/dns-query',
    ]);
  });

  test('Android imports DNS over UDP and TCP before proxy routing', () {
    Map convert(bool encrypted, String mode) => jsonDecode(
      ConfigConverter.convertClashYamlToJson(
        'dns: {enable: false}\nrules: ["MATCH,DIRECT"]',
        generalSettings: GeneralSettings(mode: mode),
        dnsSettings: DnsSettings(requireEncryptedDns: encrypted),
        requireCompleteRules: true,
        androidVpn: true,
      ),
    ) as Map;

    for (final mode in ['rule', 'global']) {
      final protected = convert(true, mode);
      expect(protected['general']['tun'], {
        'dns_mode': 'hijack',
        'dns_hijack': ['any:53'],
      });
      expect(protected['dns']['enable'], isTrue);
      expect(protected['general']['mode'], 'rule');
      expect(protected['rules'].take(2), [
        {'rule_type': 'dst_port', 'payload': '53', 'outbound': 'REJECT'},
        {'rule_type': 'dst_port', 'payload': '853', 'outbound': 'REJECT'},
      ]);
      expect(
        protected['rules'][2]['outbound'],
        mode == 'global' ? 'GLOBAL' : 'DIRECT',
      );
    }
    final compatible = convert(false, 'global');
    expect(compatible['general']['mode'], 'global');
    expect(compatible['general']['tun']['dns_hijack'], ['any:53']);
    expect(compatible['rules'].single['rule_type'], 'match');
  });

  test('preferred encryption reports only affected DNS roles once', () {
    final warnings = <String>[];
    final config = EncryptedDnsPolicy.apply(
      {
        'nameservers': ['223.5.5.5', '223.6.6.6'],
        'default_nameserver': ['192.168.1.1', '192.168.1.2'],
        'nameserver_policy': {
          'a.example': ['192.168.1.1'],
          'b.example': ['192.168.1.2'],
        },
      },
      strict: false,
      onWarning: warnings.add,
    );
    expect(config['nameservers'], [
      'https://223.5.5.5/dns-query',
      'https://223.6.6.6/dns-query',
    ]);
    expect(config['nameserver_policy'], {
      'a.example': ['192.168.1.1'],
      'b.example': ['192.168.1.2'],
    });
    expect(warnings, hasLength(1));
    expect(warnings.single, contains('default-nameserver, nameserver-policy'));
  });

  test(
    'subscription DNS remains intact after explicitly disabling protection',
    () {
      const profile = '''
dns:
  nameserver: [119.29.29.29, 223.5.5.5, tls://dot.pub]
  default-nameserver: [119.29.29.29, 114.114.114.114]
  nameserver-policy:
    '+.private.example': tcp://resolver.private.example:8080
rules: ['MATCH,DIRECT']
''';
      final settings = DnsSettings(requireEncryptedDns: false);
      final restored = DnsSettings.fromJson(settings.toJson());
      final dns =
          jsonDecode(
                ConfigConverter.convertClashYamlToJson(
                  profile,
                  dnsSettings: restored,
                  requireCompleteRules: true,
                ),
              )['dns']
              as Map;
      expect(dns['nameservers'], [
        '119.29.29.29',
        '223.5.5.5',
        'tls://dot.pub',
      ]);
      expect(dns['default_nameserver'], ['119.29.29.29', '114.114.114.114']);
      expect(dns['nameserver_policy']['+.private.example'], [
        'tcp://resolver.private.example:8080',
      ]);
      final warnings = <String>[];
      final protected =
          jsonDecode(
                ConfigConverter.convertClashYamlToJson(
                  profile,
                  dnsSettings: DnsSettings(requireEncryptedDns: true),
                  requireCompleteRules: true,
                  onWarning: warnings.add,
                ),
              )['dns']
              as Map;
      expect(protected['nameserver_policy']['+.private.example'], [
        EncryptedDnsPolicy.closedRoute,
      ]);
      expect(protected['fake_ip_filter'], contains('+.private.example'));
      expect(protected['default_nameserver'], ['tls://1.12.12.12#dot.pub']);
      expect(jsonEncode(protected), isNot(contains('114.114.114.114')));
      expect(warnings.join(), contains('1 split DNS routes'));
    },
  );
  Map<String, dynamic> convert(String dns) =>
      jsonDecode(
            ConfigConverter.convertClashYamlToJson(
              'dns:\n$dns\nrules: ["MATCH,DIRECT"]',
              dnsSettings: DnsSettings(requireEncryptedDns: true),
              requireCompleteRules: true,
              systemDnsServers: ['192.168.1.1'],
              recursiveDnsAddress: '127.0.0.1:5353',
            ),
          )['dns']
          as Map<String, dynamic>;

  test('private DNS never silently falls through to a public resolver', () {
    for (final role in ['nameserver', 'fallback', 'default-nameserver']) {
      expect(() => convert('  $role: [192.168.1.1]'), throwsException);
    }
    final guarded = convert('''
  nameserver: [https://1.1.1.1/dns-query]
  nameserver-policy:
    '+.private.test': [tcp://192.168.1.1]
    '+.mixed.test': [tcp://192.168.1.1, tls://192.168.1.2#internal.test]
    '+.empty.test': []
    '+.unverified.test': [https://internal.test/dns-query]
''');
    for (final prefix in ['private', 'empty', 'unverified']) {
      expect(guarded['nameserver_policy']['+.$prefix.test'], [
        EncryptedDnsPolicy.closedRoute,
      ]);
      expect(guarded['fake_ip_filter'], contains('+.$prefix.test'));
    }
    expect(guarded['nameserver_policy']['+.mixed.test'], [
      'tls://192.168.1.2#internal.test',
    ]);
    expect(
      () => ConfigConverter.validateDns(
        'dns: {}',
        DnsSettings(
          overrideDns: true,
          requireEncryptedDns: true,
          bootstrap: ['114.114.114.114'],
        ),
      ),
      throwsFormatException,
    );
  });

  test('only explicit bootstrap can resolve private split DNS hosts', () {
    const profile = '''
  nameserver: [https://223.5.5.5/dns-query]
  nameserver-policy:
    '+.sensitive.test': [https://dns.private.test/dns-query]
    '+.office.test': ['h3://192.0.2.2/dns-query#dns.private.test']
    '+.invalid.test': ['https://192.0.2.2/dns-query#192.0.2.3']
''';
    final implicit = convert(profile)['nameserver_policy'];
    expect(implicit['+.sensitive.test'], [EncryptedDnsPolicy.closedRoute]);
    expect(implicit['+.office.test'], [
      'h3://192.0.2.2/dns-query#dns.private.test',
    ]);
    final explicit = convert('''$profile
  default-nameserver: ['https://192.0.2.53/dns-query#dns.private.test']
''');
    expect(explicit['default_nameserver'], [
      'https://192.0.2.53/dns-query#dns.private.test',
    ]);
    expect(explicit['nameserver_policy']['+.sensitive.test'], [
      'https://dns.private.test/dns-query',
    ]);
    expect(explicit['nameserver_policy']['+.invalid.test'], [
      EncryptedDnsPolicy.closedRoute,
    ]);
    expect(explicit['fake_ip_filter'], ['+.invalid.test']);
  });

  test(
    'all interception modes round trip and strict DNS excludes passthrough',
    () async {
      for (final mode in TunDnsMode.values) {
        for (final strict in [false, true]) {
          final settings = DnsSettings.fromJson(
            DnsSettings(tunDnsMode: mode, requireEncryptedDns: strict).toJson(),
          );
          final result = jsonDecode(
            ConfigConverter.convertClashYamlToJson(
              'rules: ["MATCH,DIRECT"]',
              dnsSettings: settings,
              androidVpn: true,
              requireCompleteRules: true,
            ),
          );
          final tun = result['general']['tun'] as Map;
          final full = mode == TunDnsMode.native || mode == TunDnsMode.hijack;
          expect(settings.tunDnsMode, mode);
          expect(tun['dns_mode'], strict && !full ? 'hijack' : mode.name);
          expect(tun['dns_hijack'], full || strict ? ['any:53'] : null);
        }
      }
      final saved = <DnsSettings>[];
      final provider = DnsSettingsProvider(
        read: () async => DnsSettings(tunDnsMode: TunDnsMode.disabled),
        write: (settings) async => saved.add(settings),
        validateStrict: (_) async {},
      );
      addTearDown(provider.dispose);
      await provider.setRequireEncryptedDns(true);
      expect(saved.single.tunDnsMode, TunDnsMode.hijack);
      await provider.setTunDnsMode(TunDnsMode.auto);
      expect(provider.saveError, isNotNull);
      expect(saved, hasLength(1));
      await provider.setTunDnsMode(TunDnsMode.native);
      expect(saved.last.tunDnsMode, TunDnsMode.native);
    },
  );

  test(
    'bootstrap stays with the selected resolver and no routes are added',
    () {
      final dns = convert('  nameserver: [https://dns.google/dns-query]');
      expect(dns['nameservers'], ['https://8.8.8.8/dns-query']);
      expect(dns['default_nameserver'], dns['nameservers']);
      expect(dns['nameserver_policy'], isEmpty);
      expect(dns['fallback'], isEmpty);
      expect(jsonEncode(dns), isNot(contains('192.168.1.1')));
      expect(jsonEncode(dns), isNot(contains('127.0.0.1:5353')));
    },
  );

  test(
    'hostname-only private resolver requires explicit encrypted bootstrap',
    () {
      expect(
        () => convert('  nameserver: [tls://private.test]'),
        throwsException,
      );
      final dns = convert('''
  nameserver: [tls://private.test]
  default-nameserver: [https://1.1.1.1/dns-query]
  fallback-filter:
    domain: ['+.fallback.test']
  fallback: [tls://other.private.test]
''');
      expect(dns['nameservers'], ['tls://private.test']);
      expect(dns['fallback_filter']['domain'], ['+.fallback.test']);
    },
  );

  test('strict conversion can bootstrap from a literal IPv6 DoQ fallback', () {
    final dns = convert('''
  nameserver: [quic://dns.adguard-dns.com]
  fallback: ['quic://[2400:3200::1]:853#dns.alidns.com']
''');
    expect(dns['nameservers'], ['quic://dns.adguard-dns.com']);
    expect(dns['default_nameserver'], [
      'quic://[2400:3200::1]:853#dns.alidns.com',
    ]);
  });

  test(
    'public upgrades keep filtering profiles and reject unverified routes',
    () {
      final dns = convert('''
  nameserver: [9.9.9.9, 94.140.14.14]
  default-nameserver: ['2400:3200::1']
''');
      expect(dns['nameservers'], [
        'tls://9.9.9.9:853#dns.quad9.net',
        'tls://94.140.14.14:853#dns.adguard-dns.com',
      ]);
      expect(dns['default_nameserver'], [
        'tls://[2400:3200::1]:853#dns.alidns.com',
      ]);
      for (final address in ['104.26.4.67', '62.192.153.242']) {
        expect(
          () => convert('  nameserver: [$address]'),
          throwsA(
            predicate(
              (error) => error.toString().contains('nameservers: $address'),
            ),
          ),
        );
      }
    },
  );

  test(
    'endpoint syntax cannot be accepted here and silently lost by the core',
    () {
      for (final endpoint in [
        'tls://1.1.1.1/path',
        'quic://1.1.1.1?query',
        'tls://1.1.1.1:0',
        'tls://1.1.1.1:65536',
        'tls://1.1.1.1#',
        'https://user:password@1.1.1.1/dns-query',
        'https://1.1.1.1?without-path',
        'tls://.invalid',
        'tls://invalid.',
        'https://1.1.1.1/\u0000',
        'https://1.1.1.1:/dns-query',
        'https://1.1.1.1:0/dns-query',
        'https://1.1.1.1/\\dns',
        'https://1.1.1.1/dns-query#9.9.9.9',
        'https://1.1.1.1/dns-query#bad..name',
        'tls://1.1.1.1#_invalid',
        'tls://1.1.1.1#%64ns.google',
        'tls://1.1.1.1#999.999.999.999',
        'tls://1.1.1.1#${'x' * 64}.test',
        'https://1.1.1.1/${'x' * 8192}',
      ]) {
        expect(EncryptedDnsPolicy.accepts(endpoint), false, reason: endpoint);
      }
      expect(
        EncryptedDnsPolicy.accepts(
          'tls://[2606:4700:4700::1111]#cloudflare-dns.com',
          literal: true,
        ),
        true,
      );
    },
  );

  test(
    'privacy selection cannot silently reactivate previous root recursion',
    () async {
      final saved = <DnsSettings>[];
      final provider = DnsSettingsProvider(
        read: () async =>
            DnsSettings(requireEncryptedDns: false, useRecursiveResolver: true),
        write: (s) async => saved.add(s),
      );
      addTearDown(provider.dispose);
      await provider.setRequireEncryptedDns(true);
      await provider.setRequireEncryptedDns(false);
      expect(provider.useRecursiveResolver, false);
      expect(saved.every((s) => !s.useRecursiveResolver), true);
      await provider.setRequireEncryptedDns(true);
      await provider.setUseRecursiveResolver(true);
      expect(provider.settings.useRecursiveResolver, false);
      expect(provider.saveError, contains('Disable encrypted'));
    },
  );
}
