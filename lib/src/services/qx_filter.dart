import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Quantumult X remote filters are flat. A refreshed list may change its
/// conditions, but only the locally reviewed RULE-SET may choose an outbound.
final class QxFilter {
  static const format = 'qx-filter';
  static const validationVersion = 3;
  // Each preview or refresh gets a separate budget matching Corduit's
  // classical rule-set compiler. Reject excess patterns before publication.
  int _globs = 0;
  int _keywords = 0;
  static const _bad = FormatException('Invalid Quantumult X filter');
  static final _control = RegExp(r'[\x00-\x1f\x7f]');
  static final _separators = RegExp(r'[,()]');
  static const _ip = {'IP-CIDR', 'IP-CIDR6', 'IP-ASN', 'GEOIP'};
  static const _domain = {
    'DOMAIN',
    'DOMAIN-SUFFIX',
    'DOMAIN-KEYWORD',
    'DOMAIN-WILDCARD',
  };

  /// A QX provider has exactly one source and one policy mode. Check this
  /// before a network request, including for edited or script-generated YAML.
  static String? providerTarget(Map spec) {
    final qx = spec['format']?.toString().trim().toLowerCase() == format;
    final forced = spec.containsKey('qx-force-policy');
    if (!qx && !forced && !spec.containsKey('qx-target')) return null;
    final action = spec[forced ? 'qx-force-policy' : 'qx-target'];
    final interval = spec['interval'];
    final url = spec['url'];
    final uri = url is String && url.length <= 8192 ? Uri.tryParse(url) : null;
    if (!qx ||
        spec['type'] != 'http' ||
        spec['behavior'] != 'classical' ||
        spec.keys.any(
          (key) => !const {
            'type',
            'behavior',
            'format',
            'url',
            'interval',
            'qx-target',
            'qx-force-policy',
          }.contains(key),
        ) ||
        spec.containsKey('qx-target') == forced ||
        action is! String ||
        target(action) != action ||
        interval is! int ||
        interval < 0 ||
        interval > 0x7fffffff ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.port < 1 ||
        uri.port > 65535 ||
        RegExp(r'[\s\x00-\x1f\x7f\\#]').hasMatch(url as String)) {
      throw const FormatException('Invalid Quantumult X provider');
    }
    return action;
  }

  static String target(String text) {
    final name = text.trim();
    final lower = name.toLowerCase();
    if (lower == 'direct') return 'DIRECT';
    if (lower == 'reject') return 'REJECT';
    if (name.isEmpty ||
        name.length > 255 ||
        utf8.encode(name).length > 255 ||
        _control.hasMatch(name) ||
        name.contains(_separators) ||
        lower.startsWith('via-interface=') ||
        lower.startsWith('reject-') ||
        lower.startsWith('reject_') ||
        const {
          'no-resolve',
          'pre-matching',
          'extended-matching',
          'force-cellular',
          'multi-interface',
          'multi-interface-balance',
        }.contains(lower)) {
      throw _bad;
    }
    return name;
  }

  // Keep comment boundaries identical to the native importer. At most four
  // columns are meaningful, so untrusted rows never need a list of fields.
  static String _uncomment(String line) {
    var quote = 0;
    var escaped = false;
    var space = false;
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c < 32 || c == 127) throw _bad;
      if (escaped) {
        escaped = false;
        space = false;
        continue;
      } else if (c == 92) {
        escaped = true;
      } else if (quote == c) {
        quote = 0;
      } else if (quote == 0) {
        if (c == 34 || c == 39) {
          quote = c;
        } else if (space &&
            (c == 35 || c == 59 || (c == 47 && line.startsWith('//', i)))) {
          return line.substring(0, i).trimRight();
        }
      }
      space =
          c == 32 ||
          c == 0x85 ||
          (c > 127 && c != 0xfeff && line[i].trim().isEmpty);
    }
    return line;
  }

  static final _invalidGlob = RegExp(r'[^a-zA-Z0-9.*?_-]');
  static final _alphanumeric = RegExp(r'[a-zA-Z0-9]');
  static final _stars = RegExp(r'\*+');

  // Match the QX importer in Corduit. A wildcard in a suffix cannot consume
  // a label separator. Only the converter can supply regex operators.
  static String _domainPattern(String value, bool suffix) {
    if (value.length > 253 ||
        _invalidGlob.hasMatch(value) ||
        !_alphanumeric.hasMatch(value)) {
      throw _bad;
    }
    final pattern = value
        .split('.')
        .map((label) {
          if (label.isEmpty ||
              label.length > 63 ||
              label.startsWith('-') ||
              label.endsWith('-')) {
            throw _bad;
          }
          final collapsed = label.replaceAll(_stars, '*');
          if (collapsed == '*') return '[^.]+';
          return collapsed.replaceAll('*', '[^.]*').replaceAll('?', '[^.]');
        })
        .join('[.]');
    return '${suffix ? '(?:^|[.])' : '^'}$pattern[.]?\$';
  }

  ({String kind, String value, String? action, bool noResolve})? _row(
    String raw,
  ) {
    var line = raw.trim();
    if (line.isEmpty ||
        line.startsWith('#') ||
        line.startsWith(';') ||
        line.startsWith('//')) {
      return null;
    }
    if (line.length > 65536) throw _bad;
    line = _uncomment(line);
    final first = line.indexOf(',');
    if (first <= 0) throw _bad;
    var kind = switch (line.substring(0, first).trim().toUpperCase()) {
      'HOST' => 'DOMAIN',
      'HOST-SUFFIX' => 'DOMAIN-SUFFIX',
      'HOST-KEYWORD' => 'DOMAIN-KEYWORD',
      'HOST-WILDCARD' => 'DOMAIN-WILDCARD',
      'IP6-CIDR' => 'IP-CIDR6',
      final other => other,
    };
    final ip = _ip.contains(kind);
    if (!ip && !_domain.contains(kind) && kind != 'USER-AGENT') {
      throw _bad;
    }
    final second = line.indexOf(',', first + 1);
    var value = line.substring(first + 1, second < 0 ? null : second).trim();
    if (value.isEmpty) throw _bad;
    if (kind == 'DOMAIN' || kind == 'DOMAIN-SUFFIX') {
      if (value.endsWith('.')) {
        value = value.substring(0, value.length - 1);
        if (value.isEmpty || value.endsWith('.')) throw _bad;
      }
      if (value.contains('*') || value.contains('?')) {
        value = _domainPattern(value, kind == 'DOMAIN-SUFFIX');
        kind = 'DOMAIN-REGEX';
      }
    }
    if (kind == 'DOMAIN-WILDCARD' && utf8.encode(value).length > 4096) {
      throw _bad;
    }
    if ((kind == 'DOMAIN-REGEX' || kind == 'DOMAIN-WILDCARD') &&
        ++_globs > 4096) {
      throw _bad;
    }
    if (kind == 'DOMAIN-KEYWORD' && ++_keywords > 65536) throw _bad;
    String? action;
    var noResolve = false;
    if (second >= 0) {
      final last = line.lastIndexOf(',');
      final tail = line.substring(last + 1).trim();
      noResolve = ip && tail.toLowerCase() == 'no-resolve';
      if (!noResolve) {
        if (last != second) throw _bad;
        action = target(tail);
      } else if (last != second) {
        action = target(line.substring(second + 1, last));
      }
    }
    return (kind: kind, value: value, action: action, noResolve: noResolve);
  }

  /// When the user did not authorize force-policy, reject policy drift on
  /// refresh. A missing action uses the provider's local target.
  String? condition(String raw, String? expected) {
    final row = _row(raw);
    if (row == null) return null;
    if (row.kind == 'USER-AGENT' ||
        row.kind == 'GEOIP' ||
        (expected != null && row.action != null && row.action != expected)) {
      throw _bad;
    }
    return '${row.kind},${row.value}${row.noResolve ? ',no-resolve' : ''}';
  }

  /// Mixed actions and conditions outside the classical provider grammar
  /// remain ordered inline rules. The caller must confirm a one-time copy.
  static ({String document, String? providerTarget, int count}) preview(
    ({
      String text,
      String url,
      int interval,
      String? force,
      String? fallback,
      bool localOnly,
    })
    input,
  ) {
    final forced = input.force == null ? null : target(input.force!);
    final fallback = input.fallback == null ? null : target(input.fallback!);
    var canRefresh = !input.localOnly && input.interval >= 0;
    String? first;
    var count = 0;
    final scan = QxFilter();
    for (final raw in LineSplitter.split(input.text)) {
      final row = scan._row(raw);
      if (row == null) continue;
      final action = forced ?? row.action ?? fallback;
      if (action == null) throw const MissingQxTarget();
      first ??= action;
      if (++count > 100000) throw _bad;
      if (row.kind == 'USER-AGENT' || row.kind == 'GEOIP' || action != first) {
        canRefresh = false;
      }
    }
    if (first == null) throw _bad;
    if (!canRefresh) {
      // Only a local copy needs expanded rules in memory. A large provider
      // stays a single RULE-SET reference throughout preview and storage.
      var size = 0;
      final rules = <String>[];
      final copy = QxFilter();
      for (final raw in LineSplitter.split(input.text)) {
        final row = copy._row(raw);
        if (row == null) continue;
        final action = forced ?? row.action ?? fallback!;
        final rule =
            '${row.kind},${row.value},$action${row.noResolve ? ',no-resolve' : ''}';
        size += rule.length + 3;
        if (size > 2 << 20) throw _bad;
        rules.add(rule);
      }
      return (
        document: jsonEncode({'rules': rules}),
        providerTarget: null,
        count: count,
      );
    }
    final digest = sha256
        .convert(utf8.encode(input.url))
        .toString()
        .substring(0, 24);
    final name = 'qx-$digest';
    final document = jsonEncode({
      'rule-providers': {
        name: {
          'type': 'http',
          'behavior': 'classical',
          'format': format,
          'url': input.url,
          'interval': input.interval,
          if (forced == null) 'qx-target': first else 'qx-force-policy': first,
        },
      },
      'rules': ['RULE-SET,$name,$first'],
    });
    return (document: document, providerTarget: first, count: count);
  }
}

class MissingQxTarget implements Exception {
  const MissingQxTarget();
}
