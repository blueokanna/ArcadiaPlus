import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'module_routing.dart';
import 'module_resolvers.dart';
import 'profile_yaml.dart';
import 'rule_catalog.dart';
import 'rule_document.dart';

/// Combines local routing choices with a freshly loaded subscription.
abstract final class ProfileRuleOverrides {
  static const maxBytes = RuleDocument.maxBytes;
  static final _providerSeparators = RegExp(r'[,()\x00-\x1f\x7f]');

  static String compose((String, String) input) => prepare(input).text;

  static ({String text, Set<String> providers}) prepare(
    (String, String) input,
  ) {
    final (source, overrides) = input;
    if (overrides.trim().isEmpty) return (text: source, providers: <String>{});
    final names = <String>{};
    final doc = document(source, overrides, providerNames: names);
    return (text: jsonEncode(doc), providers: names);
  }

  static Map<String, dynamic> document(
    String source,
    String overrides, {
    Set<String>? providerNames,
  }) {
    final profile = profileYamlValue(loadYaml(source));
    if (profile is! Map<String, dynamic>) {
      throw const FormatException('The base profile must be a YAML mapping.');
    }
    if (overrides.trim().isEmpty) return profile;
    final local = _readOverrides(overrides);
    providerNames?.addAll(local.providers.keys);
    final baseRules = profile['rules'];
    final baseProviders =
        profile['rule-providers'] ?? profile['rule_providers'];
    if ((profile.containsKey('rule-providers') &&
            profile.containsKey('rule_providers')) ||
        (baseRules != null && baseRules is! List) ||
        (baseProviders != null && baseProviders is! Map)) {
      throw const FormatException(
        'The base profile has invalid routing sections.',
      );
    }
    final providers = <String, Object?>{
      if (baseProviders is Map) ..._stringKeys(baseProviders),
    };
    for (final entry in local.providers.entries) {
      if (providers.containsKey(entry.key)) {
        throw FormatException(
          'Rule provider "${entry.key}" is already declared by the profile.',
        );
      }
      providers[entry.key] = entry.value;
    }
    if (local.dns != null ||
        local.hosts != null ||
        local.exclusions != null ||
        local.settings != null) {
      final existing = profile['dns'];
      if (existing != null && existing is! Map) {
        throw const FormatException('Invalid profile DNS');
      }
      final dns = <String, dynamic>{
        ...?existing as Map?,
        if (local.dns != null) ...{
          'enable': true,
          'nameserver': [local.dns],
        },
      };
      if (profile.containsKey('hosts')) {
        if (dns.containsKey('hosts') || profile['hosts'] is! Map) {
          throw const FormatException('Conflicting profile hosts');
        }
        dns['hosts'] = profile.remove('hosts');
      }
      if (local.settings case final settings?) {
        ModuleResolvers.apply(dns, settings);
      }
      if (local.hosts != null) ModuleRouting.applyHosts(dns, local.hosts!);
      ModuleResolvers.checkAliases(dns);
      if (local.settings?['nameserver'] case final List<String> servers) {
        final pins = <String, dynamic>{};
        for (final entry in (dns['hosts'] as Map? ?? const {}).entries) {
          final key = (entry.key as String).toLowerCase().replaceFirst(
            RegExp(r'\.$'),
            '',
          );
          if (pins.containsKey(key)) {
            throw const FormatException('Ambiguous DNS bootstrap');
          }
          pins[key] = entry.value;
        }
        dns['nameserver'] = ModuleResolvers.pin(
          servers,
          dns,
          pins,
          requireBootstrap: true,
        );
        profile[ModuleResolvers.isolated] = true;
      }
      if (local.exclusions case final List<String> items) {
        final previous = dns['fake-ip-filter'];
        if (dns['enable'] == false ||
            (dns['fake-ip-filter-mode'] ?? 'blacklist') != 'blacklist' ||
            (previous != null && previous is! String && previous is! List)) {
          throw const FormatException('Conflicting Fake-IP filter');
        }
        final filters = <String>{
          if (previous is String) previous,
          if (previous is List) ...previous.cast<String>(),
          for (final item in items) 'host-glob:$item',
        };
        if (filters.where((s) => s.startsWith('host-glob:')).length > 128) {
          throw const FormatException('Too many Fake-IP exclusions');
        }
        dns['fake-ip-filter'] = filters.toList();
      }
      profile['dns'] = dns;
    }
    profile.remove('rule_providers');
    if (baseRules == null || (baseRules as List).isEmpty) {
      profile[RuleCatalog.inheritDefaultRoutingKey] = true;
    }
    if (providers.isNotEmpty) profile['rule-providers'] = providers;
    profile['rules'] = [...local.rules, if (baseRules is List) ...baseRules];
    return profile;
  }

  static Set<String> providerNames(String overrides) => overrides.trim().isEmpty
      ? const {}
      : _readOverrides(overrides).providers.keys.toSet();

  static ({
    List<String> rules,
    Map<String, Object?> providers,
    String? dns,
    Map<String, dynamic>? settings,
    Map? hosts,
    List<String>? exclusions,
  })
  _readOverrides(String input) {
    final document = RuleDocument.parse(input);
    final rules = document['rules'] ?? const [];
    final providers = document['rule-providers'] ?? const {};
    if (rules is! List || providers is! Map) {
      throw const FormatException(
        'Rules must be a list and rule-providers must be a mapping.',
      );
    }
    final strings = _stringKeys(providers);
    for (final entry in strings.entries) {
      final spec = entry.value;
      final name = entry.key;
      if (name.isEmpty ||
          name.trim() != name ||
          _providerSeparators.hasMatch(name) ||
          spec is! Map) {
        throw const FormatException(
          'A local rule provider has an invalid name or declaration.',
        );
      }
      if (spec['type'] == 'http') {
        final raw = spec['url'];
        final url = raw is String ? Uri.tryParse(raw) : null;
        if (url == null ||
            url.scheme != 'https' ||
            url.host.isEmpty ||
            url.hasFragment ||
            url.authority.contains('@') ||
            url.port < 1 ||
            url.port > 65535 ||
            RegExp(r'[\s\\]').hasMatch(raw as String)) {
          throw FormatException(
            'Rule provider "$name" requires an HTTPS URL without user information.',
          );
        }
      } else if (spec['type'] != 'inline') {
        throw FormatException(
          'Rule provider "$name" must use inline or http type.',
        );
      }
    }
    return (
      rules: rules.cast<String>(),
      providers: strings,
      dns: RuleDocument.dns[document['dns-preset']],
      settings: document['module-dns'] as Map<String, dynamic>?,
      hosts: document['module-hosts'] as Map?,
      exclusions: document['module-real-ip'] as List<String>?,
    );
  }

  static Map<String, Object?> _stringKeys(Map document) {
    final result = <String, Object?>{};
    for (final entry in document.entries) {
      final key = entry.key.toString();
      if (result.containsKey(key)) {
        throw const FormatException('Duplicate configuration key.');
      }
      result[key] = entry.value;
    }
    return result;
  }
}
