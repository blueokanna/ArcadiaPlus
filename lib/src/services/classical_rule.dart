import 'dart:io';

/// Syntax shared by file, inline and downloaded classical providers. A provider
/// contains predicates only. An extra action must never be silently discarded.
abstract final class ClassicalRule {
  static final _prefix = RegExp(r'^\d{1,3}$');
  static final _asn = RegExp(r'^\d{1,10}$');
  static final _port = RegExp(r'^\d{1,5}$');

  static bool isCidr(String value) {
    final slash = value.indexOf('/');
    if (slash <= 0 || value.contains('%')) return false;
    final bits = value.substring(slash + 1);
    if (!_prefix.hasMatch(bits)) return false;
    final address = InternetAddress.tryParse(value.substring(0, slash));
    return address != null &&
        int.parse(bits) <=
            (address.type == InternetAddressType.IPv4 ? 32 : 128);
  }

  static bool accepts(String line) {
    final comma = line.indexOf(',');
    if (comma < 1) return false;
    final kind = line.substring(0, comma).trim().toUpperCase();
    if (_logical.contains(kind)) return _Expression(line).parse();
    return _leaf(kind, line.substring(comma + 1).trim());
  }

  static const _logical = {'AND', 'OR', 'NOT'};
  static const _simple = {
    'DOMAIN',
    'DOMAIN-SUFFIX',
    'DOMAIN-KEYWORD',
    'DOMAIN-WILDCARD',
    'PROCESS-NAME',
    'PROCESS-PATH',
    'PROCESS-NAME-WILDCARD',
    'PROCESS-PATH-WILDCARD',
  };
  static const _protocols = {
    'TCP',
    'UDP',
    'HTTP',
    'HTTPS',
    'QUIC',
    'STUN',
    'DNS',
    'DOT',
    'DOH',
    'DOQ',
    'DOH3',
  };

  static bool _leaf(String kind, String value, {bool nested = false}) {
    if (value.isEmpty) return false;
    // Corduit consumes the full regex including character classes and {m,n}.
    // Its regex engine, not Dart's, compiles the expression at config validation.
    if (kind == 'DOMAIN-REGEX' ||
        kind == 'PROCESS-NAME-REGEX' ||
        kind == 'PROCESS-PATH-REGEX') {
      return true;
    }
    final modifier = value.indexOf(',');
    if (modifier >= 0) {
      final destination = kind == 'IP-CIDR' || kind == 'IP-CIDR6';
      if (!destination && kind != 'SRC-IP-CIDR' && kind != 'IP-ASN') {
        return false;
      }
      var src = false;
      var noResolve = false;
      var start = modifier + 1;
      while (true) {
        final end = value.indexOf(',', start);
        final flag = value
            .substring(start, end < 0 ? null : end)
            .trim()
            .toLowerCase();
        if (flag == 'src' && destination && !src) {
          src = true;
        } else if (flag == 'no-resolve' && !noResolve) {
          noResolve = true;
        } else {
          return false;
        }
        if (end < 0) break;
        start = end + 1;
      }
      value = value.substring(0, modifier).trimRight();
    }
    switch (kind) {
      case 'IP-CIDR':
      case 'IP-CIDR6':
      case 'SRC-IP-CIDR':
        return isCidr(value);
      case 'SRC-IP':
        return value.contains('/')
            ? isCidr(value)
            : !value.contains('%') && InternetAddress.tryParse(value) != null;
      case 'IP-ASN':
        // Corduit cannot convert an ASN into a headless logical child.
        if (nested || !_asn.hasMatch(value)) return false;
        final n = int.parse(value);
        return n > 0 && n <= 0xffffffff;
      case 'NETWORK':
        return const {'tcp', 'udp'}.contains(value.toLowerCase());
      case 'PROTOCOL':
        return _protocols.contains(value);
      case 'HOSTNAME-TYPE':
        return const {'IPv4', 'IPv6', 'DOMAIN', 'SIMPLE'}.contains(value);
      case 'SRC-PORT':
      case 'DST-PORT':
      case 'DEST-PORT':
        return _ports(value);
      default:
        return _simple.contains(kind);
    }
  }

  static int? _bound(String s) => _port.hasMatch(s) ? int.parse(s) : null;

  static bool _ports(String value) {
    var start = 0;
    while (true) {
      final slash = value.indexOf('/', start);
      final range = value.substring(start, slash < 0 ? null : slash).trim();
      final colon = range.indexOf(':');
      final sep = colon >= 0 ? colon : range.indexOf('-');
      final left = sep < 0 ? range : range.substring(0, sep).trimRight();
      final right = sep < 0 ? range : range.substring(sep + 1).trimLeft();
      final lo = colon >= 0 && left.isEmpty ? 0 : _bound(left);
      final hi = colon >= 0 && right.isEmpty ? 65535 : _bound(right);
      if (lo == null || hi == null || lo > hi || hi > 65535) return false;
      if (slash < 0) return true;
      start = slash + 1;
    }
  }
}

/// Match Corduit 0.5.3's raw parenthesis balancing and per-line limits. Scan
/// the original input once without allocating lists for each level of the tree.
final class _Expression {
  _Expression(this.source);
  final String source;
  int at = 0;
  int nodes = 0;

  bool parse() => _rule(0) && source.substring(at).trim().isEmpty;

  bool _take(int code) {
    while (at < source.length) {
      final c = source.codeUnitAt(at);
      if (c != 32 && c != 9) break;
      at++;
    }
    if (at == source.length || source.codeUnitAt(at) != code) return false;
    at++;
    return true;
  }

  bool _rule(int depth) {
    if (++nodes > 4096 || depth > 100) return false;
    final comma = source.indexOf(',', at);
    if (comma <= at) return false;
    final kind = source.substring(at, comma).trim().toUpperCase();
    at = comma + 1;
    if (ClassicalRule._logical.contains(kind)) {
      if (!_take(40)) return false;
      do {
        if (!_take(40) || !_rule(depth + 1) || !_take(41)) return false;
        if (_take(41)) return true;
      } while (kind != 'NOT' && _take(44));
      return false;
    }
    final start = at;
    var level = 0;
    while (at < source.length) {
      final c = source.codeUnitAt(at);
      if (c == 41 && level == 0) break;
      if (c == 40) level++;
      if (c == 41) level--;
      at++;
    }
    return at < source.length &&
        ClassicalRule._leaf(
          kind,
          source.substring(start, at).trim(),
          nested: true,
        );
  }
}
