import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'rule_catalog.dart';

/// Combines local routing choices with a freshly loaded subscription.
abstract final class ProfileRuleOverrides {
  static const maxBytes = 128 * 1024;
  static final _providerSeparators = RegExp(r'[,()\x00-\x1f\x7f]');

  static String compose((String, String) input) {
    final (source, overrides) = input;
    if (overrides.trim().isEmpty) return source;
    final local = _readOverrides(overrides);
    final profile = loadYaml(source);
    if (profile is! Map) {
      throw const FormatException('The base profile must be a YAML mapping.');
    }
    final baseRules = profile['rules'];
    final baseProviders =
        profile['rule-providers'] ?? profile['rule_providers'];
    if ((baseRules != null && baseRules is! List) ||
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
    return jsonEncode({
      ..._stringKeys(profile),
      RuleCatalog.inheritDefaultRoutingKey:
          baseRules == null || (baseRules as List).isEmpty,
      'rule-providers': providers,
      'rules': [...local.rules, if (baseRules is List) ...baseRules],
    }, toEncodable: (value) => value is Map ? _stringKeys(value) : value);
  }

  static Set<String> providerNames(String overrides) => overrides.trim().isEmpty
      ? const {}
      : _readOverrides(overrides).providers.keys.toSet();

  static ({List<String> rules, Map<String, Object?> providers}) _readOverrides(
    String input,
  ) {
    if (input.length > maxBytes || utf8.encode(input).length > maxBytes) {
      throw const FormatException('Local rules exceed the 128 KiB limit.');
    }
    final document = loadYaml(input);
    if (document is! Map ||
        document.keys.any((key) => key != 'rules' && key != 'rule-providers')) {
      throw const FormatException(
        'Use a YAML mapping with rules or rule-providers.',
      );
    }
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
            url.userInfo.isNotEmpty) {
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
      rules: rules.map(RuleCatalog.routingLine).toList(growable: false),
      providers: strings,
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
