import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:crypto/crypto.dart';

import 'module_dns.dart';
import 'module_resolvers.dart';
import 'profile_download.dart';
import 'rule_catalog.dart';

/// The subset of a Surge or Loon document that a saved Clash profile can
/// represent. Parsing never fetches a provider or invokes a script.
abstract final class ModuleRouting {
  static final _section = RegExp(r'''^\[([^\[\]",']+)\]\s*(?:[#;].*)?$''');
  static final _metadata = RegExp(r'^(name|desc)\s*=', caseSensitive: false);
  static final _comment = RegExp(r'\s(?:#|//)');
  static final _slots = RegExp(r'\{\{|\$\{|%APPEND%|%INSERT%');
  static final _label = RegExp(r'^[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?$');
  static final _globLabel = RegExp(
    r'^[a-z0-9_*?](?:[a-z0-9_*?-]{0,61}[a-z0-9_*?])?$',
  );
  static final _globChars = RegExp(r'[*?]');
  static final _realIp = RegExp(
    r'^(?:always-real-ip\s*=\s*(%APPEND%|%INSERT%)|dns_exclusion_list\s*=)\s*(.*)$',
    caseSensitive: false,
  );

  static List<String> realIpPatterns(Object? values) {
    const bad = FormatException('Invalid whole-host exclusion');
    if (values is! List || values.isEmpty || values.length > 128) throw bad;
    final patterns = <String>{};
    for (final value in values) {
      if (value is! String) throw bad;
      final pattern = value.trim().toLowerCase().replaceFirst(
        RegExp(r'\.$'),
        '',
      );
      if (pattern.length > 253 ||
          pattern.contains('**') ||
          _globChars.allMatches(pattern).length > 16 ||
          !pattern.split('.').every(_globLabel.hasMatch)) {
        throw bad;
      }
      patterns.add(pattern);
    }
    return patterns.toList();
  }

  static bool recognizes(String first) =>
      _section.hasMatch(first) || _metadata.hasMatch(first);

  // A quoted pattern can contain literal whitespace followed by # or //.
  static String _stripComment(String line) {
    final match = _comment.firstMatch(line);
    if (match == null) return line;
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line.codeUnitAt(i);
      if (ch == 92 && quoted) {
        i++;
      } else if (ch == 34) {
        quoted = !quoted;
      } else if (!quoted &&
          i >= match.start &&
          _comment.matchAsPrefix(line, i) != null) {
        return line.substring(0, i).trimRight();
      }
    }
    return line;
  }

  static Map<String, dynamic> read(
    Iterable<String> lines,
    Set<String>? omitted,
  ) {
    final rules = <String>[];
    final providers = <String, dynamic>{};
    final mappings = <String, String>{};
    final resolvers = ModuleResolvers();
    void add(String name, String value) {
      if (mappings.length >= 256 || mappings.containsKey(name)) {
        throw const FormatException('Duplicate host or too many mappings');
      }
      mappings[name] = value;
    }

    final exclusions = <String>[];
    var section = '';
    for (final line in lines) {
      final heading = _section.firstMatch(line)?[1];
      if (heading != null) {
        section = heading.trim().toLowerCase();
        if (section.isEmpty ||
            section.length > 80 ||
            RegExp(r'[\x00-\x1f\x7f]').hasMatch(section)) {
          throw const FormatException('Invalid section');
        }
        if (!const {
          'rule',
          'rules',
          'filter_local',
          'host',
          'hosts',
          'dns',
          'general',
        }.contains(section)) {
          if (omitted == null || omitted.length >= 64) {
            throw const FormatException('Review mixed modules through Import');
          }
          omitted.add(section);
        }
        continue;
      }
      if (section.isEmpty) {
        if (_metadata.hasMatch(line)) continue;
        throw const FormatException('Unexpected module field');
      }
      if (section != 'general' && omitted?.contains(section) == true) continue;
      final row = _stripComment(line);
      if (section == 'general') {
        if (resolvers.general(row)) continue;
        final match = _realIp.firstMatch(row);
        if (match == null) {
          if (omitted == null || omitted.length >= 64) {
            throw const FormatException(
              'Review unsupported general settings through Import',
            );
          }
          omitted.add('general (other settings)');
          continue;
        }
        if (row.length > 65536) {
          throw const FormatException('Oversized exclusion list');
        }
        final items = realIpPatterns(match[2]!.split(','));
        if (exclusions.length + items.length > 128) {
          throw const FormatException('Too many exclusions');
        }
        if (match[1]?.toUpperCase() == '%INSERT%') {
          exclusions.insertAll(0, items);
        } else {
          exclusions.addAll(items);
        }
        continue;
      }
      if (_slots.hasMatch(row) || row.length > 65536) {
        throw const FormatException(
          'Invalid module field or unresolved argument',
        );
      }
      if (section == 'dns') {
        if (resolvers.read(row) case (final name, final value)) {
          add(name, value);
        }
      } else if (section == 'host' || section == 'hosts') {
        final split = row.indexOf('=');
        if (split <= 0) throw const FormatException('Expected host mapping');
        final name = row
            .substring(0, split)
            .trim()
            .toLowerCase()
            .replaceFirst(RegExp(r'\.$'), '');
        add(name, row.substring(split + 1).trim());
      } else {
        if (rules.length >= 100000) {
          throw const FormatException('Too many rules');
        }
        rules.add(_route(row, providers));
      }
    }
    final settings = resolvers.finish();
    if (rules.isEmpty &&
        mappings.isEmpty &&
        exclusions.isEmpty &&
        settings.isEmpty) {
      throw const NoModuleRoutes();
    }
    return {
      if (rules.isNotEmpty) 'rules': rules,
      if (providers.isNotEmpty) 'rule-providers': providers,
      if (mappings.isNotEmpty) 'module-hosts': mappings,
      if (settings.isNotEmpty) 'module-dns': settings,
      if (exclusions.isNotEmpty) 'module-real-ip': exclusions,
    };
  }

  static String _route(String row, Map<String, dynamic> providers) {
    final separator = row.indexOf(',');
    if (separator < 1) return row;
    final kind = row.substring(0, separator).trim().toUpperCase();
    if (kind != 'DOMAIN-SET' && kind != 'RULE-SET') return row;
    final fields = RuleCatalog.splitFields(row);
    if (fields.length < 2) throw const FormatException('Missing provider');
    final source = fields[1].trim();
    if (kind == 'RULE-SET' && !source.contains('://')) return row;
    final url = ProfileDownload.parseAddress(source);
    if (url.scheme != 'https' ||
        url.hasFragment ||
        source.length > 8192 ||
        RegExp(r'[\s\\]').hasMatch(source)) {
      throw const FormatException('Expected an HTTPS provider');
    }
    final behavior = kind == 'DOMAIN-SET' ? 'domain' : 'classical';
    final digest = sha256
        .convert(utf8.encode(source))
        .toString()
        .substring(0, 24);
    final name = 'module-$behavior-$digest';
    providers[name] = {
      'type': 'http',
      'behavior': behavior,
      'format': 'text',
      'url': source,
      'interval': 86400,
    };
    if (providers.length > 128) {
      throw const FormatException('Too many providers');
    }
    fields[0] = 'RULE-SET';
    fields[1] = name;
    return fields.join(',');
  }

  /// Keep the original order while converting static answers and resolvers.
  static void applyHosts(Map<String, dynamic> dns, Map mappings) {
    const bad = FormatException('Invalid or conflicting host mapping');
    if (mappings.isEmpty || mappings.length > 256 || dns['enable'] == false) {
      throw bad;
    }
    Map<String, dynamic> existing(String key) {
      final value = dns[key];
      if (value == null) return {};
      if (value is! Map) throw bad;
      return Map<String, dynamic>.from(value);
    }

    final hosts = existing('hosts');
    final policy = existing('nameserver-policy');
    final pins = <String, String>{};
    final added = <String, List<String>>{};
    final order = ModuleDns(hosts.keys, policy.keys);
    for (final MapEntry(:key, :value) in mappings.entries) {
      if (key is! String ||
          value is! String ||
          key != key.toLowerCase() ||
          key.length > 253 ||
          value.length > 65536) {
        throw bad;
      }
      final wildcard = key.startsWith('*.');
      final domain = wildcard ? key.substring(2) : key;
      final remote = value.startsWith('server:');
      if (remote && _globChars.hasMatch(domain)) {
        if (key.endsWith('.') ||
            !RegExp('[a-z0-9]').hasMatch(key) ||
            InternetAddress.tryParse(
                  key.replaceFirst(RegExp(r'^(?:\*\.)+'), ''),
                ) !=
                null) {
          throw bad;
        }
        realIpPatterns([key]);
      } else if (!domain.split('.').every(_label.hasMatch) ||
          InternetAddress.tryParse(domain) != null) {
        throw bad;
      }
      final entries = (remote ? value.substring(7) : value).split(',');
      if (remote &&
          entries.length == 1 &&
          const {'system', 'syslib'}.contains(entries.single.trim())) {
        order.resolver(key, const [ModuleResolvers.physical]);
        continue;
      }
      if (entries.length > (remote ? 16 : 128)) throw bad;
      final answers = <String>{};
      for (final raw in entries) {
        final item = raw.trim();
        if (item.isEmpty || RegExp(r'[\x00-\x20\x7f\\]').hasMatch(item)) {
          throw bad;
        }
        final address = InternetAddress.tryParse(item);
        if (address != null && !item.contains('%')) {
          answers.add(address.address);
        } else if (remote && !item.contains('://')) {
          answers.add(ModuleResolvers.udp(item));
        } else if (remote) {
          final uri = Uri.tryParse(item);
          if (uri == null ||
              !const {
                'https',
                'tls',
                'quic',
                'h3',
                'tcp',
              }.contains(uri.scheme) ||
              uri.host.isEmpty ||
              uri.authority.contains('@') ||
              uri.hasFragment ||
              (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
            throw bad;
          }
          answers.add(item);
        } else {
          throw bad;
        }
      }
      if (remote) {
        order.resolver(key, answers.toList());
      } else {
        if (dns['use-hosts'] == false) throw bad;
        hosts[order.pin(key)] = answers.join(',');
        if (!wildcard) pins[key] = answers.join(',');
      }
    }
    order.writeTo(added);
    for (final entry in added.entries) {
      policy[entry.key] = ModuleResolvers.pin(entry.value, dns, pins);
    }
    if (hosts.isNotEmpty) dns['hosts'] = hosts;
    if (policy.isNotEmpty) dns['nameserver-policy'] = policy;
  }
}

final class NoModuleRoutes extends FormatException {
  const NoModuleRoutes() : super('No supported routing rules or DNS settings');
}
