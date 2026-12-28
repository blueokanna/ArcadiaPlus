import 'dart:io';
import 'dart:typed_data';

/// Write the sing-box v1 domain matcher that Corduit can load directly.
/// [source] contains validated ASCII full: and +. lines. Reverse their keys
/// in place and sort offsets so neither sorting nor walking the trie allocates
/// an object per domain or per trie node.
Future<void> encodeDomainRules(File source, File target, int entries) async {
  // SRS rules are ORed. Each matcher owns its key offsets. Reuse the input
  // buffer to copy the encoded matcher into the staged document.
  final keys = Uint8List(source.lengthSync().clamp(1, 1024 * 1024));
  var offsets = Uint32List(0);
  final input = source.openSync();
  final body = File('${target.parent.path}/body');
  final sink = body.openSync(mode: FileMode.write);
  var rules = 0;
  var total = 0;
  try {
    while (true) {
      final read = input.readIntoSync(keys);
      if (read == 0) break;
      var end = read;
      while (end > 0 && keys[end - 1] != 10) {
        end--;
      }
      if (end == 0) throw const FormatException('Incomplete domain key');
      if (end != read) input.setPositionSync(input.positionSync() - read + end);
      final block = Uint8List.sublistView(keys, 0, end);
      var count = 0;
      for (final byte in block) {
        if (byte == 10) count++;
      }
      if (offsets.length < count) offsets = Uint32List(count);
      final positions = Uint32List.sublistView(offsets, 0, count);
      _writeMatcher(block, positions, target.parent, sink, keys);
      total += count;
      rules++;
    }
  } finally {
    input.closeSync();
    sink.closeSync();
  }
  if (total != entries || total == 0) {
    throw const FormatException('Incomplete domain index');
  }
  Stream<List<int>> document() async* {
    yield _varint(rules);
    yield* body.openRead();
  }

  final output = target.openWrite()..add(const [83, 82, 83, 1]); // SRS, v1
  try {
    await output.addStream(document().transform(zlib.encoder));
  } finally {
    await output.close();
  }
}

List<int> _varint(int count) {
  final prefix = <int>[];
  while (count >= 128) {
    prefix.add((count & 127) | 128);
    count >>= 7;
  }
  return prefix..add(count);
}

void _writeMatcher(
  Uint8List keys,
  Uint32List offsets,
  Directory directory,
  RandomAccessFile output,
  Uint8List copyBuffer,
) {
  final entries = offsets.length;
  var start = 0;
  var write = 0;
  for (var i = 0; i < entries; i++) {
    final suffix = keys[start] == 43; // +.
    final domain = start + (suffix ? 2 : 5);
    final end = keys.indexOf(10, domain);
    if (end <= domain) throw const FormatException('Incomplete domain key');
    for (var left = domain, right = end - 1; left < right; left++, right--) {
      final byte = keys[left];
      keys[left] = keys[right];
      keys[right] = byte;
    }
    offsets[i] = write;
    for (var j = domain; j < end; j++) {
      final byte = keys[j];
      keys[write++] = byte >= 65 && byte <= 90 ? byte + 32 : byte;
    }
    if (suffix) keys[write++] = 10; // sing-box root-label marker
    keys[write++] = 0;
    start = end + 1;
  }
  offsets.sort((a, b) {
    while (keys[a] == keys[b]) {
      if (keys[a] == 0) return 0;
      a++;
      b++;
    }
    return keys[a] - keys[b];
  });

  final leaves = _Bitmap(File('${directory.path}/leaves'));
  final branches = _Bitmap(File('${directory.path}/branches'));
  final labels = _Bytes(File('${directory.path}/labels'));
  try {
    // The high bit marks the first key of each node at this depth. After
    // sorting, equal child labels are adjacent within each node. Each key
    // emits at most one next offset, so compaction cannot overwrite unread keys.
    const firstKey = 1 << 31;
    offsets[0] |= firstKey;
    var length = entries;
    while (length > 0) {
      var nextLength = 0;
      var previous = -1;
      for (var i = 0; i < length; i++) {
        final entry = offsets[i];
        final offset = entry & (firstKey - 1);
        final label = keys[offset];
        if (entry & firstKey != 0) {
          if (i > 0) branches.bit(true);
          leaves.bit(label == 0);
          previous = -1;
        }
        if (label == 0) continue;
        final startsChild = label != previous;
        if (startsChild) {
          labels.add(label);
          branches.bit(false);
          previous = label;
        }
        offsets[nextLength++] = (offset + 1) | (startsChild ? firstKey : 0);
      }
      branches.bit(true);
      length = nextLength;
    }
  } finally {
    leaves.close();
    branches.close();
    labels.close();
  }

  output.writeFromSync(const [
    0,
    2,
    0,
  ]); // default rule, domain item, matcher v0
  for (final part in [leaves, branches, labels]) {
    output.writeFromSync(
      _varint(part.file.lengthSync() ~/ (part is _Bitmap ? 8 : 1)),
    );
    final input = part.file.openSync();
    try {
      int read;
      while ((read = input.readIntoSync(copyBuffer)) != 0) {
        output.writeFromSync(copyBuffer, 0, read);
      }
    } finally {
      input.closeSync();
    }
  }
  output.writeFromSync(const [255, 0]); // end of conditions, invert=false
}

class _Bytes {
  _Bytes(this.file) : _output = file.openSync(mode: FileMode.write);
  final File file;
  final RandomAccessFile _output;
  final _buffer = Uint8List(16 << 10);
  int _length = 0;
  void add(int value) {
    _buffer[_length++] = value;
    if (_length == _buffer.length) {
      _output.writeFromSync(_buffer);
      _length = 0;
    }
  }

  void close() {
    try {
      _output.writeFromSync(_buffer, 0, _length);
    } finally {
      _output.closeSync();
    }
  }
}

class _Bitmap extends _Bytes {
  _Bitmap(super.file);
  int _bits = 0;
  int _word = 0;
  void bit(bool value) {
    if (value) _word |= 1 << _bits;
    if (++_bits == 64) _flushWord();
  }

  void _flushWord() {
    for (var shift = 56; shift >= 0; shift -= 8) {
      add(_word >>> shift);
    }
    _word = 0;
    _bits = 0;
  }

  @override
  void close() {
    if (_bits > 0) _flushWord();
    super.close();
  }
}
