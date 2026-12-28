import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:toml/toml.dart';
import 'package:yaml/yaml.dart';

import 'module_routing.dart';
import 'module_resolvers.dart';
import 'profile_yaml.dart';
import 'rule_catalog.dart';

/// One ordered change set. A mixed module can only be reduced to routes by
/// the import preview, where the omitted sections are shown before saving.
abstract final class RuleDocument {
  static const maxBytes = 2 << 20;
  static const dns = {
    'Cloudflare': 'https://1.1.1.1/dns-query',
    'Google': 'https://8.8.8.8/dns-query',
    'Quad9': 'tls://9.9.9.9:853#dns.quad9.net',
    'AliDNS': 'https://223.5.5.5/dns-query',
    'DNSPod': 'tls://1.12.12.12:853#dot.pub',
    'AdGuard': 'tls://94.140.14.14:853#dns.adguard-dns.com',
  };
  static const presets = {
    'category-ads-all': ('geosite', 'REJECT'),
    'private': ('geoip', 'DIRECT'),
    'cn': ('geosite', 'DIRECT'),
    'cn-ip': ('geoip', 'DIRECT'),
  };

  static String preset(String key) {
    if (dns.containsKey(key)) return jsonEncode({'dns-preset': key});
    final (folder, action) = presets[key]!;
    final name = 'arcadia-$key';
    final file = key == 'cn-ip' ? 'cn' : key;
    return jsonEncode({
      'rule-providers': {
        name: {
          'type': 'http',
          'format': 'mrs',
          'behavior': folder == 'geoip' ? 'ipcidr' : 'domain',
          'url':
              'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/$folder/$file.mrs',
          'interval': 86400,
        },
      },
      'rules': [
        'RULE-SET,$name,$action${folder == 'geoip' ? ',no-resolve' : ''}',
      ],
    });
  }

  static final _toml = RegExp(
    r'''^(?:\[\[(?:rules|payload)\]\]|["']?(?:rules|payload)["']?\s*=|\[rule-providers\.)''',
  );
  static final _yaml = RegExp(
    r'''^(?:---|[\[{\-]|["']?(?:rules|payload|rule[-_]providers|dns-preset|module-hosts|module-real-ip|module-dns)["']?\s*:)''',
  );
  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static final _domain = RegExp(
    r'^[a-zA-Z0-9_](?:[a-zA-Z0-9_-]{0,61}[a-zA-Z0-9_])?$',
  );
  static final _prefix = RegExp(r'^\d{1,3}$');
  static final _suffix = RegExp(r'^(?:\+|\*)?\.');

  static bool _use(String s) =>
      s.isNotEmpty &&
      !s.startsWith('#') &&
      !s.startsWith(';') &&
      !s.startsWith('//');

  static void checkSize(String input) {
    if (input.length > maxBytes ||
        (input.length > maxBytes ~/ 3 &&
            utf8.encode(input).length > maxBytes) ||
        input.contains('\x00')) {
      throw const FormatException(
        'Invalid document or more than 2 MiB of rules',
      );
    }
  }

  static Map<String, dynamic> parse(
    String input, {
    String? target,
    Set<String>? omitted,
  }) {
    checkSize(input);
    input = input.trim();
    if (target != null &&
        (target.isEmpty ||
            target.length > 255 ||
            target.trim() != target ||
            RegExp(r'[,()\x00-\x1f\x7f]').hasMatch(target))) {
      throw const FormatException('Invalid target');
    }
    final lines = LineSplitter.split(input).map((s) => s.trim()).where(_use);
    final first = lines.firstOrNull ?? '';
    if (first.isEmpty || first.startsWith('<')) {
      throw const FormatException('Expected routing rules');
    }
    Object? data;
    if (_toml.hasMatch(first)) {
      data = TomlDocument.parse(input).toMap();
    } else if (ModuleRouting.recognizes(first)) {
      data = ModuleRouting.read(lines, omitted);
    } else if (_yaml.hasMatch(first)) {
      data = profileYamlValue(
        loadYaml(input),
        maxItems: 200000,
        maxText: maxBytes,
      );
    } else {
      data = lines.take(100001).toList(growable: false);
    }
    if (data is List) data = <String, dynamic>{'rules': data};
    if (data is! Map ||
        data.keys.any(
          (k) => !const {
            'rules',
            'payload',
            'rule-providers',
            'rule_providers',
            'dns-preset',
            'module-hosts',
            'module-dns',
            'module-real-ip',
          }.contains(k),
        ) ||
        (data.containsKey('rules') && data.containsKey('payload')) ||
        (data.containsKey('rule_providers') &&
            data.containsKey('rule-providers'))) {
      throw const FormatException('Expected rules, payload or rule-providers');
    }
    final rows = data.containsKey('payload')
        ? data['payload']
        : data.containsKey('rules')
        ? data['rules']
        : const [];
    final providers = data.containsKey('rule_providers')
        ? data['rule_providers']
        : data.containsKey('rule-providers')
        ? data['rule-providers']
        : const {};
    final hosts = data['module-hosts'];
    final settings = data.containsKey('module-dns')
        ? ModuleResolvers.checked(data['module-dns'])
        : null;
    final exclusions = data.containsKey('module-real-ip')
        ? ModuleRouting.realIpPatterns(data['module-real-ip'])
        : null;
    if (rows is! List ||
        rows.length > 100000 ||
        providers is! Map ||
        providers.length > 128 ||
        (data.containsKey('module-hosts') &&
            (hosts is! Map || hosts.isEmpty || hosts.length > 256)) ||
        (data.containsKey('dns-preset') &&
            (!dns.containsKey(data['dns-preset']) ||
                settings?.containsKey('nameserver') == true)) ||
        (rows.isEmpty &&
            providers.isEmpty &&
            hosts == null &&
            settings == null &&
            exclusions == null &&
            !data.containsKey('dns-preset'))) {
      throw const FormatException('Invalid or empty rule document');
    }
    ModuleResolvers.checkSystem(settings, hosts as Map?);
    return {
      if (rows.isNotEmpty)
        'rules': [
          for (final item in rows)
            _normalize(RuleCatalog.routingLine(item).trim(), target),
        ],
      if (providers.isNotEmpty) 'rule-providers': providers,
      'module-hosts': ?hosts,
      'module-dns': ?settings,
      'module-real-ip': ?exclusions,
      if (data.containsKey('dns-preset')) 'dns-preset': data['dns-preset'],
    };
  }

  static String _normalize(String line, String? target) {
    if (line.isEmpty || _control.hasMatch(line) || line.length > 65536) {
      throw const FormatException('Invalid rule');
    }
    final fields = RuleCatalog.splitFields(line);
    if (fields.length == 1) {
      if (target == null) throw const MissingRuleTarget();
      final parts = line.split('/');
      final ip = InternetAddress.tryParse(parts.first);
      if (ip != null && !line.contains('%') && parts.length <= 2) {
        final max = ip.rawAddress.length * 8;
        final bits = parts.length == 1
            ? max
            : _prefix.hasMatch(parts.last)
            ? int.tryParse(parts.last)
            : null;
        if (bits != null && bits >= 0 && bits <= max) {
          return '${max == 32 ? 'IP-CIDR' : 'IP-CIDR6'},${ip.address}/$bits,$target';
        }
      }
      final name = line.replaceFirst(_suffix, '');
      if (name.length > 253 || !name.split('.').every(_domain.hasMatch)) {
        throw const FormatException('Invalid domain or CIDR');
      }
      return '${line == name ? 'DOMAIN' : 'DOMAIN-SUFFIX'},$name,$target';
    }
    final type = fields[0].trim().toUpperCase();
    fields[0] =
        const {
          'HOST': 'DOMAIN',
          'HOST-SUFFIX': 'DOMAIN-SUFFIX',
          'HOST-KEYWORD': 'DOMAIN-KEYWORD',
          'HOST-WILDCARD': 'DOMAIN-WILDCARD',
          'DEST-PORT': 'DST-PORT',
          'IP6-CIDR': 'IP-CIDR6',
          'FINAL': 'MATCH',
        }[type] ??
        type;
    final index = fields[0] == 'MATCH' ? 1 : 2;
    if (fields.first.isEmpty || (index == 2 && fields[1].trim().isEmpty)) {
      throw const FormatException('Missing rule condition');
    }
    if (fields.length == index ||
        const {
          'no-resolve',
          'extended-matching',
          'pre-matching',
        }.contains(fields[index].trim().toLowerCase())) {
      if (target == null) throw const MissingRuleTarget();
      fields.insert(index, target);
    }
    final action = fields[index].trim().toUpperCase();
    if (action.isEmpty) throw const FormatException('Empty action');
    if (action == 'DIRECT' || action == 'REJECT') fields[index] = action;
    return fields.join(',');
  }

  static ({String text, List<String> omitted}) merge(
    (String, String, String?) request,
  ) {
    final (original, added, target) = request;
    final omitted = <String>{};
    final next = parse(added, target: target, omitted: omitted);
    final base = original.trim().isEmpty
        ? <String, dynamic>{}
        : parse(original);
    final providers = <String, dynamic>{...?base['rule-providers'] as Map?};
    for (final entry in (next['rule-providers'] as Map? ?? const {}).entries) {
      if (providers.containsKey(entry.key)) {
        throw const FormatException('Duplicate provider');
      }
      providers[entry.key] = entry.value;
    }
    final hosts = <String, dynamic>{...?next['module-hosts'] as Map?};
    for (final entry in (base['module-hosts'] as Map? ?? const {}).entries) {
      if (hosts.containsKey(entry.key)) {
        throw const FormatException('Duplicate host');
      }
      hosts[entry.key] = entry.value;
    }
    final settings = <String, dynamic>{...?base['module-dns'] as Map?};
    for (final entry in (next['module-dns'] as Map? ?? const {}).entries) {
      if (entry.key == 'aliases') {
        settings['aliases'] = ModuleResolvers.aliases(
          settings['aliases'] ?? const {},
          entry.value,
        );
        continue;
      }
      if (settings.containsKey(entry.key)) {
        throw const FormatException('Duplicate DNS setting');
      }
      settings[entry.key] = entry.value;
    }
    if (settings.containsKey('nameserver') &&
        (base.containsKey('dns-preset') || next.containsKey('dns-preset'))) {
      throw const FormatException('Duplicate default DNS servers');
    }
    if (hosts.isNotEmpty) {
      ModuleResolvers.checkSystem(settings, hosts);
      final table = {...settings};
      ModuleRouting.applyHosts(table, hosts);
      ModuleResolvers.checkAliases(table);
    }
    final routes = [...?next['rules'] as List?, ...?base['rules'] as List?];
    final exclusions = {
      ...?next['module-real-ip'] as List?,
      ...?base['module-real-ip'] as List?,
    };
    if (exclusions.length > 128) {
      throw const FormatException('Too many exclusions');
    }
    if (routes.length > 100000 || providers.length > 128) {
      throw const FormatException('Too many rules or providers');
    }
    final document = {
      ...base,
      ...next,
      if (providers.isNotEmpty) 'rule-providers': providers,
      if (hosts.isNotEmpty) 'module-hosts': hosts,
      if (settings.isNotEmpty) 'module-dns': settings,
      if (exclusions.isNotEmpty) 'module-real-ip': exclusions.toList(),
      if (routes.isNotEmpty) 'rules': routes,
    };
    var text = const JsonEncoder.withIndent('  ').convert(document);
    if (text.length > maxBytes ||
        (text.length > maxBytes ~/ 3 && utf8.encode(text).length > maxBytes)) {
      text = jsonEncode(document);
    }
    checkSize(text);
    return (text: text, omitted: omitted.toList());
  }
}

final class MissingRuleTarget extends FormatException {
  const MissingRuleTarget()
    : super('Choose a target for conditions without an action');
}
