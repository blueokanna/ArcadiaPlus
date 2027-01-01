import 'package:yaml/yaml.dart';

/// Preserve coordinates for the editor without retaining or quoting a line
/// that may contain a subscription URL, a private key or a node password.
Object? loadProfileYaml(String text) {
  try {
    return loadYaml(text);
  } on YamlException catch (error) {
    final at = error.span?.start;
    if (at == null) throw const FormatException('Invalid profile syntax');
    throw FormatException(
      'Invalid profile syntax at line ${at.line + 1}, column ${at.column + 1}',
    );
  }
}

const _credentials = {
  'username',
  'password',
  'psk',
  'token',
  'auth-str',
  'obfs-password',
};

final _numberStart = RegExp(r'^[+\-0-9.]');
final _decimal = RegExp(r'^[+-]?(?:\.\d+|\d+(?:\.\d*)?)(?:[eE][+-]?\d+)?$');
final _yamlStringTag = RegExp(r'(?:^|\s)(?:!!str|!<tag:yaml.org,2002:str>)\s');

// JSON keys and quoted YAML scalars are literal strings, even when their
// value is the same as the YAML merge operator.
bool _mergeKey(YamlMap map) {
  final key = map.nodes.keys.firstWhere((key) => key.value == '<<');
  return key is YamlScalar &&
      key.style == ScalarStyle.PLAIN &&
      !_yamlStringTag.hasMatch(key.span.text);
}

// Go's YAML decoder also recognizes binary, legacy octal and digit separators
// in plain scalars. Read the spelling before Dart rounds large integers or
// wraps a hexadecimal uint64. Quoted values and explicit strings stay intact.
Object? _credential(YamlScalar scalar) {
  const invalid = FormatException('Unsupported numeric proxy credential');
  final value = scalar.value;
  if (value is bool) throw invalid;
  if (value is String &&
      (scalar.style != ScalarStyle.PLAIN ||
          value.length > 256 ||
          !_numberStart.hasMatch(value))) {
    return value;
  }
  if (value is! String && value is! num) return value;
  if (scalar.span.length > 512) throw invalid;
  final spelling = scalar.span.text;
  if (value is String && _yamlStringTag.hasMatch(spelling)) return value;
  final raw = value is String ? value : spelling.split(RegExp(r'\s+')).last;
  if (raw.length > 256) throw invalid;
  final plain = raw.replaceAll('_', '');
  final signed = plain.startsWith('+') || plain.startsWith('-');
  final magnitude = signed ? plain.substring(1) : plain;
  final prefix = magnitude.length >= 2
      ? magnitude.substring(0, 2).toLowerCase()
      : '';
  final radix = switch (prefix) {
    '0x' => 16,
    '0o' => 8,
    '0b' => 2,
    _ => magnitude.startsWith('0') ? 8 : 10,
  };
  final digits = const {'0x', '0o', '0b'}.contains(prefix)
      ? magnitude.substring(2)
      : magnitude;
  if (digits.isNotEmpty &&
      !digits.startsWith('+') &&
      !digits.startsWith('-') &&
      digits.trim() == digits) {
    final n = BigInt.tryParse(digits, radix: radix);
    if (n != null) {
      final integer = plain.startsWith('-') ? -n : n;
      if (integer.bitLength <= (signed ? 63 : 64)) return '$integer';
    }
  }
  if (!_decimal.hasMatch(plain)) {
    if (value is num && !value.isFinite) throw invalid;
    return raw;
  }
  // Invalid octal digits and overflowing decimal integers fall back to a
  // float. Go keeps the original text if ParseFloat itself overflows.
  final number = double.tryParse(plain);
  if (number == null || !number.isFinite) return raw;
  final parts = number.toStringAsExponential().split('e');
  final exponent = int.parse(parts[1]);
  final power = exponent.abs().toString().padLeft(2, '0');
  return '${parts.first}E${exponent < 0 ? '-' : '+'}$power';
}

/// Materialize a bounded tree for validation, native conversion and local edits.
/// A small YAML document can expand into a huge tree via nested aliases.
Object? profileYamlValue(
  Object? value, {
  int maxItems = 1 << 21,
  int maxText = 32 << 20,
  bool reuseConverted = false,
  bool proxyNodes = false,
}) {
  var remaining = maxItems;
  var remainingText = maxText;
  void countText(String text) {
    remainingText -= text.length;
    if (remainingText < 0) {
      throw const FormatException('Expanded profile text exceeds its limit');
    }
  }

  Object? convert(Object? item, int depth, {bool node = false}) {
    if (--remaining < 0 || depth > 64) {
      throw const FormatException('Profile structure exceeds its limits');
    }
    if (item is Map) {
      // Dialect translators have already produced a private, string-keyed
      // document. Apply the same limits to their output without cloning the
      // entire tree again. Never reuse a parser node or a YAML alias.
      if (reuseConverted) {
        if (item is! Map<String, dynamic> || item is YamlMap) {
          throw const FormatException('Expected a translated profile');
        }
        for (final entry in item.entries) {
          countText(entry.key);
          convert(entry.value, depth + 1);
        }
        return item;
      }
      final result = <String, dynamic>{};
      final merges = <Map<String, dynamic>>[];
      for (final entry in item.entries) {
        final key = entry.key.toString();
        countText(key);
        if (result.containsKey(key)) {
          throw const FormatException(
            'Duplicate configuration key after YAML conversion',
          );
        }
        var child = entry.value;
        if (entry.key == '<<' &&
            item is YamlMap &&
            (child is Map || child is List) &&
            _mergeKey(item)) {
          final sources = convert(child, depth + 1, node: node);
          for (final source in sources is List ? sources : [sources]) {
            if (source is! Map<String, dynamic>) {
              throw const FormatException('Invalid YAML merge source');
            }
            merges.add(source);
          }
          continue;
        }
        if (node && item is YamlMap && _credentials.contains(key)) {
          final scalar = item.nodes[entry.key];
          if (scalar is YamlScalar) child = _credential(scalar);
        }
        if (item is YamlMap &&
            child is num &&
            (const {'short-id', 'shortId', 'short_id'}.contains(key) ||
                (key == 'key' && item['type'] == 'sudoku'))) {
          // YAML can parse a hex ID as a number. Recover the exact spelling
          // before serializing a subscription with local rules to JSON.
          final raw = item.nodes[entry.key]?.span.text;
          if (raw != null &&
              (key == 'key'
                      ? RegExp(r'^(?:[a-fA-F0-9]{64}){1,2}$')
                      : RegExp(r'^[a-fA-F0-9]{1,16}$'))
                  .hasMatch(raw)) {
            child = raw;
          }
        }
        result[key] = convert(
          child,
          depth + 1,
          node: key == 'proxies' || key == 'payload' && child is List,
        );
      }
      for (final source in merges) {
        for (final entry in source.entries) {
          if (!result.containsKey(entry.key)) result[entry.key] = entry.value;
        }
      }
      return result;
    }
    if (item is List) {
      if (reuseConverted) {
        if (item is YamlList) {
          throw const FormatException('Expected a translated profile');
        }
        for (final child in item) {
          convert(child, depth + 1);
        }
        return item;
      }
      return [for (final child in item) convert(child, depth + 1, node: node)];
    }
    if (item is String) countText(item);
    return item;
  }

  return convert(value, 0, node: proxyNodes);
}
