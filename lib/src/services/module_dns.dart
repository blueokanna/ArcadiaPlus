import 'dart:convert';

/// Translate first-match module selectors to Corduit DNS keys. Simple tables
/// retain native suffix matching. Ordinals survive sorting and serialization.
final class ModuleDns {
  static const _conflict = FormatException('Invalid or conflicting DNS policy');
  static final _ordinal = RegExp(r'^host-glob:([0-9]+):(.+)$');
  static final _special = RegExp(r'[*?]');
  final _taken = <String>{};
  final _pins = <String>{};
  final _native = <String>{};
  final _patterns = <String>[];
  final _servers = <String, List<String>>{};
  int _last = 0;
  bool _ordered = false;

  ModuleDns(Iterable<String> hosts, Iterable<String> policies) {
    _pins.addAll(hosts.map(_canonical));
    _taken.addAll(_pins);
    final positions = <int>{};
    for (final key in policies.expand((k) => k.split(','))) {
      final name = _canonical(key);
      final match = _ordinal.firstMatch(name);
      if (match != null) {
        final pos = int.tryParse(match[1]!);
        if (pos == null ||
            pos < 1 ||
            pos > 65535 ||
            !positions.add(pos) ||
            positions.length > 256) {
          throw _conflict;
        }
        if (pos > _last) _last = pos;
        _patterns.add(match[2]!);
        _taken.add(_selector(match[2]!));
        _ordered = true;
      } else if (name.startsWith('host-glob:')) {
        throw _conflict;
      } else if (!name.contains(':')) {
        _native.add(name);
        _taken.add(name);
        _ordered |= name.contains('*');
      }
    }
  }

  static String _canonical(String key) => key
      .trim()
      .toLowerCase()
      .replaceFirst(RegExp(r'\.$'), '')
      .replaceFirst(RegExp(r'^\+?\.'), '*.');

  // Surge *.example excludes the apex. Native *.example includes it.
  static String _selector(String name) {
    if (!_special.hasMatch(name)) return name;
    if (name.startsWith('*.') && !_special.hasMatch(name.substring(2))) {
      return '*.$name';
    }
    return 'host-glob:$name';
  }

  String _claim(String name) {
    final selector = _selector(name);
    if (!_taken.add(selector)) throw _conflict;
    final domain = name.startsWith('*.') ? name.substring(2) : name;
    for (final dot in '.'.allMatches(domain)) {
      final parent = '*.*.${domain.substring(dot.end)}';
      if (_pins.contains(parent)) throw _conflict;
      if (_taken.contains(parent)) _ordered = true;
    }
    return selector;
  }

  String pin(String name) {
    final selector = _claim(name);
    // A static answer always precedes an upstream, even a more specific one.
    if (_patterns.any((p) => _intersects(name, p)) ||
        _native.any((p) => _intersectsNative(name, p))) {
      throw _conflict;
    }
    _pins.add(selector);
    return selector;
  }

  void checkAlias(String name) {
    if (_pins.any((p) => _intersectsNative(name, p)) ||
        _patterns.any((p) => _intersects(name, p)) ||
        _native.any((p) => _intersectsNative(name, p))) {
      throw _conflict;
    }
  }

  void resolver(String name, List<String> servers) {
    final selector = _claim(name);
    _patterns.add(name);
    if (_patterns.length > 256) throw _conflict;
    _ordered |= selector.startsWith('host-glob:') || _servers.length >= 128;
    _servers[name] = servers;
  }

  void writeTo(Map<String, dynamic> policy) {
    if (!_ordered) {
      for (final entry in _servers.entries) {
        policy[_selector(entry.key)] = entry.value;
      }
      return;
    }
    if (_last + _servers.length > 65535) throw _conflict;
    final groups = <String, (List<String>, List<String>)>{};
    for (final entry in _servers.entries) {
      final group = groups.putIfAbsent(
        jsonEncode(entry.value),
        () => (<String>[], entry.value),
      );
      group.$1.add('host-glob:${++_last}:${entry.key}');
    }
    if (groups.length > 128) throw _conflict;
    for (final (names, servers) in groups.values) {
      policy[names.join(',')] = servers;
    }
  }

  // Native wildcards consume entire labels. Only the leading star can match
  // zero or multiple labels. A wildcard pin needs at least one extra label.
  static bool _intersectsNative(String pin, String pattern) {
    final descendants = pin.startsWith('*.');
    final suffix = (descendants ? pin.substring(2) : pin).split('.');
    final labels = pattern.split('.');
    var i = suffix.length;
    for (var j = labels.length - 1; j >= 0; j--) {
      if (labels[j] == '*' && j == 0) return true;
      if (i == 0) return descendants;
      i--;
      if (labels[j] != '*' && labels[j] != suffix[i]) return false;
    }
    return !descendants && i == 0;
  }

  // Compare whole-host globs from the right. A star crosses label boundaries,
  // while a question mark consumes one character inside a label.
  static bool _intersects(String pin, String pattern) {
    final wildcard = pin.startsWith('*.');
    var i = pin.length - 1;
    var j = pattern.length - 1;
    var star = -1;
    var retry = -1;
    while (i >= (wildcard ? 1 : 0)) {
      if (j >= 0 && pattern[j] == '*') {
        if (wildcard) return true;
        star = j--;
        retry = i;
      } else if (j >= 0 &&
          (pattern[j] == pin[i] || (pattern[j] == '?' && pin[i] != '.'))) {
        j--;
        i--;
      } else if (star >= 0) {
        i = --retry;
        j = star - 1;
      } else {
        return false;
      }
    }
    if (wildcard) return j >= 0;
    while (j >= 0 && pattern[j] == '*') {
      j--;
    }
    return j < 0;
  }
}
