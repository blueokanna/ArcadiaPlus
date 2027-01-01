import 'dart:convert';

import 'profile_yaml.dart';

part 'mihomo_overrides.dart';

final class UnsupportedProbeStatus extends FormatException {
  const UnsupportedProbeStatus()
    : super('The proxy engine accepts HTTP probe status codes 200–399');
}

/// Resolve group membership once for previews, validation and engine startup.
/// Explicit members do not have to match the positive provider filter.
abstract final class MihomoGroups {
  static const _dynamic = {
    'use',
    'include-all',
    'include-all-proxies',
    'include-all-providers',
    'filter',
    'exclude-filter',
    'exclude-type',
    'empty-fallback',
  };
  static const invalid = FormatException(
    'Invalid proxy provider or group membership',
  );

  static bool needed(Map doc) =>
      doc.containsKey('proxy-providers') ||
      doc.containsKey('<<') ||
      doc['proxy-groups'] is List &&
          (doc['proxy-groups'] as List).any(
            (g) =>
                g is Map &&
                (g.containsKey('<<') || _dynamic.any(g.containsKey)),
          );

  static String _name(dynamic value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 512 ||
        value.trim() != value ||
        value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw invalid;
    }
    return value;
  }

  static List<String> _members(dynamic value) {
    if (value == null) return [];
    if (value is! List) throw invalid;
    return value.map(_name).toList();
  }

  /// Apply the same socket defaults to static and provider nodes. Do this
  /// after provider edits so a cleared option cannot reappear in the engine.
  static Map<String, dynamic> normalizeSocketOptions(
    Map<String, dynamic> source,
  ) {
    if (!_ProviderEdit.defaults.keys.any(source.containsKey)) return source;
    final copy = Map<String, dynamic>.of(source);
    _ProviderEdit.checkDefaults(copy);
    return copy;
  }

  // Corduit classifies a probe before returning its latency. Only a union
  // equivalent to its complete success range can be applied without changing
  // which nodes an automatic group considers healthy.
  static void checkExpectedStatus(Object? value, {bool active = true}) {
    if (value == null) return;
    if (value is! String && value is! int) throw invalid;
    final text = value.toString().trim();
    if (text.isEmpty) return;
    if (text.length > 2048) throw invalid;
    if (text == '*') {
      if (active) throw const UnsupportedProbeStatus();
      return;
    }
    final ranges = <(int, int)>[];
    for (final token in text.split('/')) {
      final parts = token.split('-');
      if (parts.length > 2) throw invalid;
      final low = int.tryParse(parts.first.trim(), radix: 10);
      final high = int.tryParse(parts.last.trim(), radix: 10);
      if (low == null ||
          high == null ||
          low < 100 ||
          high > 599 ||
          low > high) {
        throw invalid;
      }
      ranges.add((low, high));
    }
    if (!active) return;
    ranges.sort((a, b) => a.$1.compareTo(b.$1));
    var next = 200;
    for (final (low, high) in ranges) {
      if (low < 200 || low > next || high > 399) {
        throw const UnsupportedProbeStatus();
      }
      if (high >= next) next = high + 1;
    }
    if (next != 400) throw const UnsupportedProbeStatus();
  }

  static void _checkHealth(Object? health) {
    if (health == null) return;
    if (health is! Map ||
        health['enable'] != null && health['enable'] is! bool ||
        health['lazy'] != null && health['lazy'] is! bool ||
        health['url'] != null && health['url'] is! String) {
      throw invalid;
    }
    for (final (key, max) in const [
      ('interval', 0x7fffffff),
      ('timeout', 60000),
    ]) {
      final raw = health[key];
      if (raw == null) continue;
      final n = raw is String ? int.tryParse(raw, radix: 10) : raw;
      if (n is! int || n < 0 || n > max) throw invalid;
      health[key] = n;
    }
    checkExpectedStatus(
      health['expected-status'],
      active: health['enable'] == true,
    );
  }

  // Go sorts UTF-8 strings in Unicode scalar order. Move surrogate pairs
  // after all BMP characters without encoding each name on every comparison.
  static int _compareNames(String a, String b) {
    int rank(int unit) =>
        unit >= 0xd800 && unit <= 0xdfff ? unit + 0x10000 : unit;
    for (var i = 0; i < a.length && i < b.length; i++) {
      final left = a.codeUnitAt(i);
      final right = b.codeUnitAt(i);
      if (left != right) return rank(left) - rank(right);
    }
    return a.length - b.length;
  }

  static Map<String, dynamic> expand(Map raw) {
    final doc = profileYamlValue(raw) as Map<String, dynamic>;
    final definitions = doc.remove('proxy-providers') ?? const {};
    final proxies = doc['proxies'] ?? <dynamic>[];
    final groups = doc['proxy-groups'] ?? const [];
    if (definitions is! Map || proxies is! List || groups is! List) {
      throw invalid;
    }
    final types = <String, String>{'DIRECT': 'direct', 'REJECT': 'reject'};
    final budget = _FilterBudget();
    final local = <String>[];
    for (final p in proxies) {
      if (p is! Map) throw invalid;
      final name = _name(p['name']);
      if (types.containsKey(name)) throw invalid;
      types[name] = p['type'].toString();
      local.add(name);
    }
    local.sort(_compareNames);
    final fallbackTargets = types.keys.toSet();
    for (final g in groups) {
      if (g is! Map) throw invalid;
      final name = _name(g['name']);
      if (types.containsKey(name)) throw invalid;
      types[name] = g['type']?.toString() ?? 'select';
    }
    final providers = <String, List<String>>{};
    for (final entry in definitions.entries) {
      final id = _name(entry.key);
      final provider = entry.value;
      if (provider is! Map ||
          provider['type'] != 'inline' ||
          provider['payload'] is! List) {
        throw invalid;
      }
      final filter = _MembershipFilter(provider, budget);
      final overrides = provider['override'] ?? const {};
      if (overrides is! Map ||
          overrides.keys.any(
            (k) => !const {
              'additional-prefix',
              'additional-suffix',
              'proxy-name',
              'override-expr',
              'dialer-proxy',
              'udp',
              'udp-over-tcp',
              'up',
              'down',
              'skip-cert-verify',
              'sni',
              'servername',
              'client-fingerprint',
              'tfo',
              'mptcp',
              'ip-version',
              'interface-name',
              'routing-mark',
              'name-cert-verify',
            }.contains(k),
          )) {
        throw invalid;
      }
      final prefix = overrides['additional-prefix'] ?? '';
      final suffix = overrides['additional-suffix'] ?? '';
      final rename = overrides['proxy-name'] ?? const [];
      if (prefix is! String ||
          suffix is! String ||
          prefix.length + suffix.length > 512 ||
          rename is! List ||
          rename.length > 32) {
        throw invalid;
      }
      final replacements = rename.map(_NameReplacement.new).toList();
      final edits = _ProviderEdit.parse(overrides['override-expr']);
      for (final field in const [
        'udp',
        'udp-over-tcp',
        'skip-cert-verify',
        'tfo',
        'mptcp',
      ]) {
        if (overrides.containsKey(field) && overrides[field] is! bool) {
          throw invalid;
        }
      }
      final dialer = overrides['dialer-proxy'] ?? provider['dialer-proxy'];
      if (dialer != null && dialer != '') _name(dialer);
      _checkHealth(provider['health-check']);
      // Mihomo filters source names before applying overrides. Each pattern
      // contributes its matches in source order, with the first match winning.
      final candidates = <String, Map<String, dynamic>>{};
      for (final item in provider['payload'] as List) {
        if (item is! Map<String, dynamic>) throw invalid;
        final original = _name(item['name']);
        final type = _name(item['type']);
        if (filter.excludes(original, type)) continue;
        candidates.putIfAbsent(original, () => item);
      }
      final names = providers[id] = [];
      for (final original in filter.ordered(candidates.keys)) {
        final item = candidates[original]!;
        var renamed = original;
        for (final replacement in replacements) {
          renamed = replacement.apply(renamed, budget);
        }
        if (proxies.length >= 10000) throw invalid;
        final node = <String, dynamic>{
          ...item,
          'name': '$prefix$renamed$suffix',
          if (dialer != null && dialer != '') 'dialer-proxy': dialer,
          for (final key in overrides.keys)
            if (!key.startsWith('additional-') &&
                key != 'proxy-name' &&
                key != 'override-expr')
              key: overrides[key],
        };
        for (final edit in edits) {
          edit.apply(node, budget);
        }
        _ProviderEdit.checkDefaults(node);
        final name = _name(node['name']);
        if (types.containsKey(name)) throw invalid;
        types[name] = item['type'] as String;
        names.add(name);
        proxies.add(node);
      }
      if (names.isEmpty) throw invalid;
    }
    if (providers.isNotEmpty) doc['proxies'] = proxies;
    final allProviders = providers.keys.toList()..sort(_compareNames);
    var remaining = 1 << 20;
    var textBudget = 32 << 20;
    for (final group in groups.cast<Map>()) {
      if (!_dynamic.any(group.containsKey)) continue;
      if (group['type'] == 'relay') throw invalid;
      bool flag(String key) {
        final value = group[key] ?? false;
        if (value is! bool) throw invalid;
        return value;
      }

      final filter = _MembershipFilter(group, budget);
      final fallback = group['empty-fallback'];
      if (fallback != null && !fallbackTargets.contains(_name(fallback))) {
        throw invalid;
      }
      final members = <String>[];
      // Bound intermediate membership before extending a list. Repeated use
      // entries can multiply a small source even when exclusions remove it all.
      void append(String name) {
        textBudget -= name.length;
        if (--remaining < 0 || textBudget < 0) throw invalid;
        members.add(name);
      }

      // Resolve explicit references before exclusions. A misspelled member
      // must not disappear behind a filter and activate the empty fallback.
      for (final name in _members(group['proxies'])) {
        if (name != 'GLOBAL' && !types.containsKey(name)) throw invalid;
        append(name);
      }
      final all = flag('include-all');
      final includeLocal = flag('include-all-proxies') || all;
      if (includeLocal) {
        for (final name in local) {
          if (filter.include.isEmpty) append(name);
          for (final pattern in filter.include) {
            if (filter._matches(pattern, name)) append(name);
          }
        }
      }
      final use = flag('include-all-providers') || all
          ? allProviders
          : _members(group['use']);
      if (members.isEmpty && use.isEmpty && !includeLocal) throw invalid;
      final sources = use.length + (members.isEmpty ? 0 : 1);
      if (members.isNotEmpty && definitions.containsKey(group['name'])) {
        throw invalid;
      }
      for (final id in use) {
        final nodes = providers[id];
        if (nodes == null) throw invalid;
        filter.ordered(nodes).forEach(append);
        final health = definitions[id]['health-check'];
        if (health is Map &&
            (group['url'] == null || group['url'] == '') &&
            health['url'] is String &&
            health['url'] != '') {
          group['url'] = health['url'];
          if (sources == 1 && health['enable'] == true) {
            for (final key in ['timeout', 'interval']) {
              if (health[key] != null && health[key] != 0) {
                group[key] ??= health[key];
              }
            }
          }
        }
      }
      final ordered = sources > 1 && filter.include.length > 1
          ? {...filter.ordered(members), ...members}
          : members;
      final result = <String>[];
      for (final name in ordered) {
        if (filter.excludes(name, types[name] ?? '')) continue;
        result.add(name);
      }
      // Never manufacture a DIRECT route for a missing provider or an empty group.
      if (result.isEmpty && fallback != null) {
        result.add(fallback as String);
      }
      for (final key in _dynamic) {
        group.remove(key);
      }
      group['proxies'] = result;
    }
    return doc;
  }
}

class _FilterBudget {
  int _remaining = 64 << 20;
  void spend(int work) {
    _remaining -= work;
    if (_remaining < 0) throw MihomoGroups.invalid;
  }

  void charge(String name, _FilterPattern pattern) {
    final width = name.length + 1;
    var work = width * pattern.paths;
    for (var i = 0; i < pattern.repeats; i++) {
      work *= width;
      if (work > 1 << 22) throw MihomoGroups.invalid;
    }
    spend(work);
  }
}

typedef _FilterPattern = ({RegExp regex, int paths, int repeats});

// Count alternatives by addition within a group and multiplication across
// successive groups. Repetition counts belong to a path, not the whole list
// of alternatives. No group containing a choice or repeat can itself repeat.
final class _FilterFrame {
  int paths = 1, alternatives = 0, repeats = 0, maxRepeats = 0;
  bool complex = false;

  void branch() {
    alternatives += paths;
    if (alternatives > 1024) throw MihomoGroups.invalid;
    if (repeats > maxRepeats) maxRepeats = repeats;
    paths = 1;
    repeats = 0;
  }

  void combine(int choices, int variable) {
    paths *= choices;
    repeats += variable;
    if (paths > 1024 || repeats > 2) throw MihomoGroups.invalid;
  }
}

class _MembershipFilter {
  _MembershipFilter(Map spec, this.budget)
    : include = _patterns(spec['filter']),
      exclude = _patterns(spec['exclude-filter']),
      types = _text(spec['exclude-type'])
          .split('|')
          .where((s) => s.isNotEmpty)
          .map(_type)
          .toSet();
  final List<_FilterPattern> include, exclude;
  final Set<String> types;
  final _FilterBudget budget;

  static String _text(dynamic value) {
    if (value == null) return '';
    if (value is! String || value.length > 2048) throw MihomoGroups.invalid;
    return value;
  }

  static List<_FilterPattern> _patterns(dynamic value) {
    final text = _text(value);
    if (text.isEmpty) return [];
    final patterns = text.split('`');
    if (patterns.length > 32) throw MihomoGroups.invalid;
    return patterns.map(_pattern).toList();
  }

  static final _count = RegExp(r'\{(\d{1,3})(?:,(\d{0,3}))?\}');

  static _FilterPattern _pattern(String s, {List<int>? captureOrder}) {
    final insensitive = s.startsWith('(?i)');
    final expression = insensitive ? s.substring(4) : s;
    final frames = [_FilterFrame()];
    final named = <int>[];
    var inClass = false;
    var repeatedGroup = false;
    for (var i = 0; i < expression.length; i++) {
      final c = expression[i];
      if (c == r'\') {
        if (++i >= expression.length || '123456789k'.contains(expression[i])) {
          throw MihomoGroups.invalid;
        }
        if ('pPu'.contains(expression[i]) &&
            expression.startsWith('{', i + 1)) {
          i = expression.indexOf('}', i + 2);
          if (i < 0) throw MihomoGroups.invalid;
        }
      } else if (inClass) {
        if (c == ']') inClass = false;
      } else if (c == '[') {
        inClass = true;
      } else if (c == '(') {
        if (frames.length >= 32) throw MihomoGroups.invalid;
        frames.add(_FilterFrame());
        if (expression.startsWith('?', i + 1)) {
          if (captureOrder != null &&
              expression.startsWith('?<', i + 1) &&
              !expression.startsWith('?<=', i + 1) &&
              !expression.startsWith('?<!', i + 1)) {
            named.add(captureOrder.length + named.length);
          }
          i++;
        } else if (captureOrder != null) {
          captureOrder.add(captureOrder.length + named.length);
        }
      } else if (c == ')') {
        if (frames.length < 2) throw MihomoGroups.invalid;
        final child = frames.removeLast()..branch();
        repeatedGroup = child.complex;
        if (repeatedGroup) frames.last.complex = true;
        frames.last.combine(child.alternatives, child.maxRepeats);
        continue;
      } else if (c == '|') {
        frames.last.complex = true;
        frames.last.branch();
      } else if ('+*{?'.contains(c)) {
        if (repeatedGroup && c != '?') throw MihomoGroups.invalid;
        frames.last.complex = true;
        if (c == '{') {
          final range = _count.matchAsPrefix(expression, i);
          if (range == null) throw MihomoGroups.invalid;
          final low = int.parse(range[1]!);
          final high = range[2] == '' ? 512 : int.parse(range[2] ?? range[1]!);
          if (low > high || high > 512) throw MihomoGroups.invalid;
          if (high - low < 16) {
            frames.last.combine(high - low + 1, 0);
          } else {
            frames.last.combine(1, 1);
          }
          i = range.end - 1;
        } else if (c == '?') {
          frames.last.combine(2, 0);
        } else if (i + 1 < expression.length) {
          // A final greedy wildcard never has to retry a failing suffix.
          frames.last.combine(1, 1);
        }
        if (expression.startsWith('?', i + 1)) i++;
      }
      repeatedGroup = false;
    }
    if (frames.length != 1) throw MihomoGroups.invalid;
    // regexp2 numbers anonymous captures first, then named captures. Dart
    // numbers both kinds together in order of opening parenthesis.
    captureOrder?.addAll(named);
    final root = frames.single..branch();
    try {
      return (
        regex: RegExp(expression, caseSensitive: !insensitive, unicode: true),
        paths: root.alternatives,
        repeats: root.maxRepeats,
      );
    } on FormatException {
      throw MihomoGroups.invalid;
    }
  }

  static String _type(String type) => switch (type.trim().toLowerCase()) {
    'ss' => 'shadowsocks',
    'ssr' => 'shadowsocksr',
    'hy2' => 'hysteria2',
    'select' => 'selector',
    'url-test' => 'urltest',
    'load-balance' => 'loadbalance',
    final value => value,
  };
  bool _matches(_FilterPattern pattern, String name) {
    budget.charge(name, pattern);
    return pattern.regex.hasMatch(name);
  }

  bool excludes(String name, String type) =>
      types.contains(_type(type)) || exclude.any((r) => _matches(r, name));
  Iterable<String> ordered(Iterable<String> names) => include.isEmpty
      ? names
      : {
          for (final pattern in include)
            ...names.where((n) => _matches(pattern, n)),
        };
}

final class _NameReplacement {
  _NameReplacement(Object? spec) {
    if (spec is! Map ||
        spec.length != 2 ||
        spec['pattern'] is! String ||
        spec['target'] is! String) {
      throw MihomoGroups.invalid;
    }
    pattern = _MembershipFilter._pattern(
      _MembershipFilter._text(spec['pattern']),
      captureOrder: _captures,
    );
    target = _MembershipFilter._text(spec['target']);
    _tokens = _reference.allMatches(target).toList(growable: false);
  }

  final _captures = [0];
  late final _FilterPattern pattern;
  late final String target;
  late final List<RegExpMatch> _tokens;
  static final _reference = RegExp(r"\$([\$&`'+_]|\d+|\{\w+\})");

  String apply(String name, _FilterBudget budget) {
    budget.charge(name, pattern);
    var copied = 0;
    final result = StringBuffer();
    for (final match in pattern.regex.allMatches(name)) {
      if (_captures.length != match.groupCount + 1) throw MihomoGroups.invalid;
      // Charge empty capture substitutions as well as the expanded text.
      budget.spend(target.length + 1);
      result.write(name.substring(copied, match.start));
      var start = 0;
      for (final token in _tokens) {
        result.write(target.substring(start, token.start));
        final group = token[1]!;
        if (group == r'$') {
          result.write(r'$');
        } else if (group == '&') {
          result.write(match[0]);
        } else if (group == '`') {
          result.write(name.substring(0, match.start));
        } else if (group == "'") {
          result.write(name.substring(match.end));
        } else if (group == '_') {
          result.write(name);
        } else if (group == '+') {
          result.write(match[_captures.last] ?? '');
        } else {
          final key = group.startsWith('{')
              ? group.substring(1, group.length - 1)
              : group;
          final number = int.tryParse(key, radix: 10);
          if (number != null && number <= match.groupCount) {
            result.write(match[_captures[number]] ?? '');
          } else if (match.groupNames.contains(key)) {
            result.write(match.namedGroup(key) ?? '');
          } else {
            // Unresolved regexp2 references are literal replacement text.
            result.write(token[0]);
          }
        }
        if (result.length > 512) throw MihomoGroups.invalid;
        start = token.end;
      }
      result.write(target.substring(start));
      if (result.length > 512) throw MihomoGroups.invalid;
      copied = match.end;
    }
    result.write(name.substring(copied));
    if (result.length > 512) throw MihomoGroups.invalid;
    budget.spend(result.length);
    return result.toString();
  }
}
