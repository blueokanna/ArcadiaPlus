import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;

import 'package:yaml/yaml.dart';

import 'module_routing.dart';
import 'module_dns.dart';
import 'mihomo_groups.dart';
import 'profile_preview.dart';
import 'profile_yaml.dart';
import 'transport_import.dart';

part 'sing_box_profile.dart';
part 'surge_profile.dart';

/// Convert only the working copy. Storage and the editor retain the source.
abstract final class ProfileFormat {
  static final _section = RegExp(
    r'^\s*\[(?:General|Proxy|Proxy Group|Rule|Host)\]\s*(?:[#;].*)?$',
    caseSensitive: false,
    multiLine: true,
  );

  static bool isSurge(String text) {
    final first = text.trimLeft();
    return (first.startsWith('[') ||
            first.startsWith('#') ||
            first.startsWith(';') ||
            first.startsWith('//')) &&
        _section.hasMatch(first);
  }

  static Object? load(String text, {void Function(String)? onPreview}) {
    if (isSurge(text)) return _SurgeProfile.parse(text);
    final doc = readSource(text);
    if (doc is Map &&
        (doc.containsKey('outbounds') ||
            doc.containsKey('endpoints') && !doc.containsKey('proxies'))) {
      onPreview?.call(ProfilePreview.index(text, doc['route']));
      return _SingBoxProfile.parse(_map(profileYamlValue(doc)));
    }
    onPreview?.call(ProfilePreview.index(text, doc));
    if (doc is Map && MihomoGroups.needed(doc)) return MihomoGroups.expand(doc);
    return doc;
  }

  /// Materialize a mutable document once. Plain YAML still needs merge and
  /// scalar handling. Translated profiles only need the final size check.
  static Map<String, dynamic> document(
    String text, {
    void Function(String)? onPreview,
    Map<String, dynamic> Function(List)? onNodeList,
  }) {
    final raw = load(text, onPreview: onPreview);
    if (raw is List && onNodeList != null) {
      return onNodeList(profileYamlValue(raw, proxyNodes: true) as List);
    }
    if (raw is! Map) {
      throw const FormatException('The profile must contain a YAML mapping.');
    }
    return profileYamlValue(raw, reuseConverted: raw is! YamlMap)
        as Map<String, dynamic>;
  }

  /// Read the source without resolving providers. Only sing-box JSON can use
  /// C-style comments. Mask them at equal UTF-16 offsets so preview spans still
  /// refer to the original file, including comments before the routing table.
  static Object? readSource(String text) {
    if ((!text.contains('//') && !text.contains('/*')) ||
        (!text.contains('"outbounds"') && !text.contains('"endpoints"'))) {
      return loadProfileYaml(text);
    }
    final first = text.trimLeft();
    if (!first.startsWith('{') &&
        !first.startsWith('//') &&
        !first.startsWith('/*')) {
      return loadProfileYaml(text);
    }
    var quoted = false;
    var awaitingValue = false;
    var start = 0;
    final masked = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final c = text.codeUnitAt(i);
      if (c == 34) {
        awaitingValue = false;
        quoted = !quoted;
      } else if (quoted) {
        if (c == 92) i++;
      } else if (c == 47) {
        final int end;
        if (text.startsWith('//', i)) {
          final newline = text.indexOf(_newline, i + 2);
          end = newline < 0 ? text.length : newline;
        } else if (text.startsWith('/*', i)) {
          final close = text.indexOf('*/', i + 2);
          if (close < 0) throw _unsupported;
          end = close + 2;
        } else {
          return loadProfileYaml(text);
        }
        masked
          ..write(text.substring(start, i))
          ..write(' ' * (end - i));
        start = end;
        i = end - 1;
      } else if (c == 58) {
        awaitingValue = true;
      } else if (c == 32 || c == 9 || c == 10 || c == 13) {
        continue;
      } else if (c == 123 || c == 91) {
        awaitingValue = false;
      } else if (c == 44 || c == 125 || c == 93) {
        // A YAML value such as `password: /*text*/` is not a JSON comment.
        if (awaitingValue) return loadProfileYaml(text);
      } else {
        // A plain YAML scalar may contain a URL or comment delimiters. Only
        // JSON literals and numbers are legal outside strings in JSONC.
        final token = _jsonScalar.matchAsPrefix(text, i);
        if (token == null) return loadProfileYaml(text);
        awaitingValue = false;
        i = token.end - 1;
      }
    }
    if (start == 0) return loadProfileYaml(text);
    masked.write(text.substring(start));
    final document = loadProfileYaml(masked.toString());
    if (document is Map &&
        (document.containsKey('outbounds') ||
            document.containsKey('endpoints'))) {
      return document;
    }
    return loadProfileYaml(text);
  }

  static final _newline = RegExp(r'[\r\n]');
  static final _jsonScalar = RegExp(
    r'true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?',
  );
}

const _unsupported = FormatException(
  'Unsupported or ambiguous profile setting',
);
final _controls = RegExp(r'[\x00-\x1f\x7f]');

Map<String, dynamic> _map(Object? value) =>
    value is Map<String, dynamic> ? value : throw _unsupported;

String _text(Object? value) =>
    value is String && value.trim().isNotEmpty && !_controls.hasMatch(value)
    ? value
    : throw _unsupported;

String _label(Object? value) {
  final label = _text(value);
  if (label.length > 512 || label.trim() != label || label.contains(',')) {
    throw _unsupported;
  }
  return label;
}

void _fields(Map<String, dynamic> value, Set<String> keys) {
  if (value.keys.any((k) => !keys.contains(k))) throw _unsupported;
}

int _positive(Object? value) => value is int && value > 0 && value <= 0x7fffffff
    ? value
    : throw _unsupported;
