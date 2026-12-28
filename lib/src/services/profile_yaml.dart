import 'package:yaml/yaml.dart';

/// Materialize a bounded tree for validation, native conversion and local edits.
/// A small YAML document can expand into a huge tree via nested aliases.
Object? profileYamlValue(
  Object? value, {
  int maxItems = 1 << 21,
  int maxText = 32 << 20,
}) {
  var remaining = maxItems;
  var remainingText = maxText;
  void countText(String text) {
    remainingText -= text.length;
    if (remainingText < 0) {
      throw const FormatException('Expanded profile text exceeds its limit');
    }
  }

  Object? convert(Object? item, int depth) {
    if (--remaining < 0 || depth > 64) {
      throw const FormatException('Profile structure exceeds its limits');
    }
    if (item is Map) {
      final result = <String, dynamic>{};
      for (final entry in item.entries) {
        final key = entry.key.toString();
        countText(key);
        if (result.containsKey(key)) {
          throw const FormatException(
            'Duplicate configuration key after YAML conversion',
          );
        }
        var child = entry.value;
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
        result[key] = convert(child, depth + 1);
      }
      return result;
    }
    if (item is List) {
      return [for (final child in item) convert(child, depth + 1)];
    }
    if (item is String) countText(item);
    return item;
  }

  return convert(value, 0);
}
