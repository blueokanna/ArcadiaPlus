import 'qx_filter.dart';

/// Materialises the individual GEOSITE categories a Clash profile references.
/// Classical lists retain exact, suffix, keyword and regular-expression rules.
abstract final class RuleCatalog {
  static final _category = RegExp(r'^[a-z0-9][a-z0-9_@!.-]*$');
  static const maxDepth = 8;

  /// Only a document explicitly picked from disk has local file authority.
  /// A Clash HTTP provider's optional `path` is a cache hint, never a source.
  static void requirePortableSources(Object? section) {
    if (section is! Map) return;
    for (final provider in section.values) {
      if (provider is Map &&
          provider['type']?.toString().toLowerCase() == 'file') {
        throw const FormatException(
          'File rule providers require a local profile',
        );
      }
    }
  }

  /// Compile a terminal action to the same representation used by provider
  /// discovery, group validation, previews and the engine bridge.
  static String routingLine(Object? value) {
    if (value is String && value.trim().isNotEmpty) return value;
    if (value is! Map ||
        value.keys.any(
          (k) =>
              !const {'match', 'action', 'outbound', 'no-resolve'}.contains(k),
        )) {
      throw const FormatException('Invalid routing action fields');
    }
    final match = value['match'];
    final verb = value['action'];
    final target = switch (verb) {
      'route' => value['outbound'],
      'direct' => 'DIRECT',
      'reject' => 'REJECT',
      _ => throw const FormatException('Expected route, direct or reject'),
    };
    if (match is! String ||
        match.trim().isEmpty ||
        match.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        target is! String ||
        target.trim().isEmpty ||
        target != target.trim() ||
        target.contains(RegExp(r'[,()\x00-\x1f\x7f]')) ||
        (verb != 'route' && value.containsKey('outbound')) ||
        (value.containsKey('no-resolve') && value['no-resolve'] is! bool)) {
      throw const FormatException(
        'Invalid match, outbound or no-resolve in routing action',
      );
    }
    final predicate = match.trim();
    final fields = splitFields(predicate);
    final kind = fields.first.trim().toUpperCase();
    final terminal = kind == 'MATCH' || kind == 'FINAL';
    final noResolve = value['no-resolve'] == true;
    if (fields.length != (terminal ? 1 : 2) ||
        (!terminal && fields.last.trim().isEmpty) ||
        (noResolve &&
            !const {
              'IP-CIDR',
              'IP-CIDR6',
              'GEOIP',
              'RULE-SET',
            }.contains(kind))) {
      throw const FormatException(
        'Expected a single predicate without an outbound',
      );
    }
    final line =
        '${terminal ? 'MATCH' : predicate},$target${noResolve ? ',no-resolve' : ''}';
    final compiled = splitFields(line);
    if (compiled.length != fields.length + (noResolve ? 2 : 1) ||
        compiled[fields.length] != target) {
      throw const FormatException('Malformed routing action predicate');
    }
    return line;
  }

  // Keep the generated rule names separate from user-defined provider names.
  static const _loyalSets = {
    'private': 'domain',
    'reject': 'domain',
    'proxy': 'domain',
    'gfw': 'domain',
    'direct': 'domain',
    'telegramcidr': 'ipcidr',
    'lancidr': 'ipcidr',
    'cncidr': 'ipcidr',
  };

  static const proxySites = [
    'haijiao.com',
    '51cg1.com',
    '51cg.fun',
    'wacg4.com',
    'jtqirlgiz.cc',
  ];

  // Hostnames observed on the entry page and in HLS manifests. CDN siblings
  // can belong to unrelated customers, so route these by exact name.
  static const proxyHosts = [
    'xgbsdif.kviaifdim.cc',
    'jyxhcnw.wromxmwh.cc',
    'pic.ksfwni.cn',
    'hls.ksfwni.cn',
    'ts.zhixunkeji.xyz',
    'mts.hhjd.mobi',
    'tx-vv.doudou520.online',
  ];

  static final _regexField = RegExp(
    r'(?:^|\()\s*((?:DOMAIN|PROCESS-NAME|PROCESS-PATH|URL)-REGEX|USER-AGENT)\s*,\s*',
    caseSensitive: false,
  );
  static final _repeat = RegExp(r'\{[0-9]+,[0-9]*\}');

  /// Hide literal punctuation from the Clash field scanner while keeping all
  /// offsets into the original rule. A regex may contain e.g. `[(),]`, `\(`
  /// or `{1,3}` inside a logical condition.
  static String _structuralText(String text) {
    StringBuffer? result;
    var copied = 0;
    var scanned = 0;
    for (final match in _regexField.allMatches(text)) {
      if (match.start < scanned) continue;
      var groups = 0;
      var i = match.end;
      final kind = match[1]!.toUpperCase();
      if ((kind == 'URL-REGEX' || kind == 'USER-AGENT') &&
          i < text.length &&
          text.codeUnitAt(i) == 34) {
        final start = i++;
        while (i < text.length && text.codeUnitAt(i) != 34) {
          if (text.codeUnitAt(i) == 92) i++;
          i++;
        }
        if (i >= text.length) {
          throw const FormatException('Unclosed HTTP pattern');
        }
        i++;
        (result ??= StringBuffer())
          ..write(text.substring(copied, start))
          ..write(' ' * (i - start));
        copied = scanned = i;
        continue;
      }
      if (kind == 'USER-AGENT') continue;
      while (i < text.length) {
        final ch = text.codeUnitAt(i);
        var end = i;
        if (ch == 92 && i + 1 < text.length) {
          // escaped character
          end = i + 2;
        } else if (ch == 91) {
          // character class, including nested classes
          var depth = 1;
          end = i + 1;
          while (end < text.length && depth > 0) {
            final c = text.codeUnitAt(end++);
            if (c == 92 && end < text.length) {
              end++;
            } else if (c == 91) {
              depth++;
            } else if (c == 93) {
              depth--;
            }
          }
        } else if (ch == 123) {
          end = _repeat.matchAsPrefix(text, i)?.end ?? i;
        }
        if (end > i) {
          (result ??= StringBuffer())
            ..write(text.substring(copied, i))
            ..write(' ' * (end - i));
          copied = i = end;
          continue;
        }
        if (groups == 0 && (ch == 41 || ch == 44)) break;
        if (ch == 40) groups++;
        if (ch == 41) groups--;
        i++;
      }
      scanned = i;
    }
    return result == null
        ? text
        : (result..write(text.substring(copied))).toString();
  }

  static List<String> splitFields(String rule) {
    final syntax = _structuralText(rule);
    final fields = <String>[];
    var start = 0;
    var depth = 0;
    for (var i = 0; i < rule.length; i++) {
      switch (syntax.codeUnitAt(i)) {
        case 40:
          depth++;
        case 41:
          if (depth > 0) depth--;
        case 44:
          if (depth == 0) {
            fields.add(rule.substring(start, i));
            start = i + 1;
          }
      }
    }
    return fields..add(rule.substring(start));
  }

  static String? stripOuterParens(String text) {
    if (!text.startsWith('(') || !text.endsWith(')')) return null;
    final syntax = _structuralText(text);
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      if (syntax.codeUnitAt(i) == 40) depth++;
      if (syntax.codeUnitAt(i) == 41 && --depth == 0) {
        return i == text.length - 1 ? text.substring(1, i) : null;
      }
    }
    return null;
  }

  /// A regex payload can itself contain `(GEOSITE,cn)`. Only visit the
  /// condition field of logical operators and the first two fields of leaves.
  static String _visit(
    String rule,
    String? Function(String, String) visit, [
    int depth = 0,
  ]) {
    final comma = rule.indexOf(',');
    if (comma < 0 || depth > maxDepth) return rule;
    final kind = rule.substring(0, comma).trim().toUpperCase();
    if (kind == 'GEOSITE' || kind == 'RULE-SET') {
      final next = rule.indexOf(',', comma + 1);
      final end = next < 0 ? rule.length : next;
      final replacement = visit(kind, rule.substring(comma + 1, end).trim());
      return replacement == null ? rule : '$replacement${rule.substring(end)}';
    }
    if (kind != 'AND' && kind != 'OR' && kind != 'NOT' && kind != 'SUB-RULE') {
      return rule;
    }
    final fields = splitFields(rule);
    final inner = stripOuterParens(fields[1].trim());
    if (inner == null) return rule;
    if (kind == 'SUB-RULE') {
      fields[1] = '(${_visit(inner, visit, depth + 1)})';
      return fields.join(',');
    }
    final children = splitFields(inner);
    for (var i = 0; i < children.length; i++) {
      final body = stripOuterParens(children[i].trim());
      if (body != null) children[i] = '(${_visit(body, visit, depth + 1)})';
    }
    fields[1] = '(${children.join(',')})';
    return fields.join(',');
  }

  static Iterable<({String kind, String name})> references(Map document) sync* {
    final tables = subRules(document);
    final rules = document['rules'] as List? ?? const [];
    final sources = [rules, ...tables.values];
    final providers = document['rule-providers'] ?? document['rule_providers'];
    final pinned = <String, String>{};
    if (providers is Map) {
      for (final entry in providers.entries) {
        final spec = entry.value;
        if (spec is! Map) continue;
        final policy = QxFilter.providerTarget(spec);
        if (policy != null) {
          final name = entry.key;
          if (name is! String ||
              name.isEmpty ||
              name.trim() != name ||
              RegExp(r'[,()\x00-\x1f\x7f]').hasMatch(name)) {
            throw const FormatException('Invalid Quantumult X provider name');
          }
          pinned[name] = policy;
        }
      }
    }
    final referenced = <String>{};
    for (final (index, source) in sources.expand((table) => table).indexed) {
      final rule = routingLine(source);
      final refs = <({String kind, String name})>[];
      _visit(rule, (kind, name) {
        // A remote filter is reviewed as a single flat RULE-SET. A second
        // reference in a logical predicate could assign a different action.
        if (kind == 'RULE-SET' && pinned.containsKey(name)) {
          final fields = rule.split(',').map((s) => s.trim()).toList();
          if (index >= rules.length ||
              fields.length != 3 ||
              fields.first.toUpperCase() != kind ||
              fields[1] != name ||
              fields.last != pinned[name] ||
              !referenced.add(name)) {
            throw const FormatException('Conflicting Quantumult X rule policy');
          }
        }
        refs.add((kind: kind, name: name));
        return null;
      });
      yield* refs;
    }
    if (referenced.length != pinned.length) {
      throw const FormatException(
        'Quantumult X provider needs a matching RULE-SET',
      );
    }
  }

  static Map<String, List> subRules(Map document) {
    if (document.containsKey('sub-rules') &&
        document.containsKey('sub_rules')) {
      throw const FormatException('Duplicate sub-rule declarations');
    }
    final source = document['sub-rules'] ?? document['sub_rules'];
    if (source == null) return const {};
    if (source is! Map) {
      throw const FormatException('sub-rules must be a mapping');
    }
    final result = <String, List>{};
    for (final MapEntry(:key, :value) in source.entries) {
      if (key is! String ||
          key.isEmpty ||
          key.trim() != key ||
          RegExp(r'[,()\x00-\x1f\x7f]').hasMatch(key) ||
          value is! List ||
          value.isEmpty) {
        throw const FormatException('Invalid sub-rule table');
      }
      result[key] = value;
    }
    return result;
  }

  static const inheritDefaultRoutingKey = '_arcadia_inherit_default_routing';

  static bool usesDefaultRouting(Map document) =>
      (document['rules'] as List? ?? const []).isEmpty ||
      document[inheritDefaultRoutingKey] == true;

  static bool usesDefaultProviders(Map document, {bool rulesOmitted = false}) =>
      (rulesOmitted
          ? document[inheritDefaultRoutingKey] == true
          : usesDefaultRouting(document)) &&
      (document['proxies'] as List? ?? const []).isNotEmpty;

  static Map<String, dynamic> expand(Map document) {
    if (document.containsKey('rule-providers') &&
        document.containsKey('rule_providers')) {
      throw const FormatException('Duplicate rule provider declarations');
    }
    final raw = document['rule-providers'] ?? document['rule_providers'];
    if (raw != null && raw is! Map) {
      throw const FormatException('rule-providers must be a mapping');
    }
    final providers = <String, dynamic>{
      if (raw is Map) ...Map<String, dynamic>.from(raw),
    };
    final reserved = {
      ...providers.keys,
      for (final ref in references(document))
        if (ref.kind == 'RULE-SET') ref.name,
    };
    final names = <String, String>{};
    String supply(String category) => names.putIfAbsent(category, () {
      var key = category;
      while (!reserved.add(key)) {
        key = '_geosite_$key';
      }
      providers[key] = {
        'type': 'http',
        'behavior': 'domain',
        '_geosite': true,
        'format': 'text',
        'url':
            'https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo/geosite/classical/$category.list',
        'interval': 86400,
      };
      return key;
    });
    String? rewrite(String kind, String name) {
      if (kind != 'GEOSITE') return null;
      final category = name.toLowerCase();
      return _category.hasMatch(category)
          ? 'RULE-SET,${supply(category)}'
          : null;
    }

    final useDefaults = usesDefaultProviders(document);
    final subTables = subRules(document);
    final defaultSets = <String, String>{};
    if (useDefaults) {
      for (final entry in _loyalSets.entries) {
        var name = 'loyalsoldier-${entry.key}';
        while (!reserved.add(name)) {
          name = '_$name';
        }
        defaultSets[entry.key] = name;
        providers[name] = {
          'type': 'http',
          'behavior': entry.value,
          'format': 'yaml',
          'url':
              'https://cdn.jsdelivr.net/gh/Loyalsoldier/clash-rules@release/${entry.key}.txt',
          'interval': 86400,
        };
      }
    }
    return {
        ...Map<String, dynamic>.from(document),
        '_defaultRuleSets': defaultSets,
        '_defaultCnProvider': useDefaults ? supply('cn') : null,
        if (document['rules'] case final List rules)
          'rules': [
            for (final rule in rules) _visit(routingLine(rule), rewrite),
          ],
        if (subTables.isNotEmpty)
          'sub-rules': {
            for (final entry in subTables.entries)
              entry.key: [
                for (final rule in entry.value)
                  _visit(routingLine(rule), rewrite),
              ],
          },
        'rule-providers': providers,
      }
      ..remove('sub_rules')
      ..remove('rule_providers');
  }

  static void requireAvailable(Map document, Set<String> available) {
    final missing = references(document)
        .where((ref) => ref.kind == 'GEOSITE' || !available.contains(ref.name))
        .map((ref) => '${ref.kind},${ref.name}')
        .toSet();
    if (missing.isNotEmpty) {
      throw FormatException(
        'Required routing data unavailable: ${missing.join(', ')}',
      );
    }
  }
}
