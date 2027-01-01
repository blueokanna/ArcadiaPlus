import 'dart:convert';

/// Count actual bytes before decoding or retaining each chunk. File providers
/// and compressed HTTP responses can omit the size or report a smaller one.
Stream<List<int>> boundedBytes(
  Stream<List<int>> source,
  int limit, {
  required Exception overflow,
  void Function(int bytes)? onBytes,
}) {
  var remaining = limit;
  return source.map<List<int>>((chunk) {
    remaining -= chunk.length;
    if (remaining < 0) throw overflow;
    onBytes?.call(chunk.length);
    return chunk;
  });
}

/// Count UTF-8 bytes without allocating another full copy of the document.
int utf8Length(String text) {
  var size = 0;
  for (final rune in text.runes) {
    size += switch (rune) {
      <= 0x7f => 1,
      <= 0x7ff => 2,
      <= 0xffff => 3,
      _ => 4,
    };
  }
  return size;
}

/// Encode only when the file or socket can consume another block. UTF-8 needs
/// at most three bytes per UTF-16 code unit, including unpaired surrogates.
Stream<List<int>> utf8Blocks(String text) async* {
  const units = 16 * 1024;
  var start = 0;
  while (start < text.length) {
    var end = (start + units).clamp(0, text.length);
    if (end < text.length && (text.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
      end--;
    }
    yield utf8.encoder.convert(text, start, end);
    start = end;
  }
}
