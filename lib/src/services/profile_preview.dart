import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:yaml/yaml.dart';

import '../utils/bounded_bytes.dart';
import 'profile_download.dart';

/// Only for consumers that never evaluate the routing table. The parser
/// supplies offsets during import, so a rule-like string inside credentials,
/// comments or an embedded document can never be mistaken for a section.
abstract final class ProfilePreview {
  static const _minimum = 128 << 10;
  static const _maximum = 512 << 10;
  static const _channel = MethodChannel('com.arcadiaplus/proxy');
  static final _format = RegExp(r'^(\d{1,7}):(\d{1,7}):([a-f0-9]{64})$');

  static String index(String text, Object? owner) {
    if (text.length < _minimum || owner is! YamlMap) return '';
    final rules = owner.nodes['rules'];
    if (rules is! YamlList || rules.isEmpty) return '';
    final key = owner.nodes.keys.firstWhere((key) => key.value == 'rules');
    final before = key.span.end.offset;
    final start = rules.span.start.offset;
    var end = rules.span.end.offset;
    if (start < before ||
        start - before > 512 ||
        end - start < _minimum ||
        text.length - end + before > _maximum ||
        !RegExp(r'^\s*:\s*$').hasMatch(text.substring(before, start)) ||
        !const ['[', '-'].contains(text[start])) {
      return '';
    }
    // A shared anchor may make the rules part of another section. An alias
    // can refer backwards, in which case its span is not below this key.
    final anchor = text.indexOf('&', start);
    if (anchor >= 0 && anchor < end) return '';
    while (end > start && ' \n\r\t'.contains(text[end - 1])) {
      end--;
    }
    final prefix = text.indexOf(':', before) + 1;
    final head = utf8Length(text.substring(0, prefix));
    final tail = utf8Length(text.substring(end));
    if (head + tail > _maximum) return '';
    late Digest digest;
    final hash = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback((d) => digest = d.single),
    )..add(ascii.encode('$head:$tail:'));
    final encoder = utf8.encoder.startChunkedConversion(hash);
    for (var offset = 0; offset < text.length; offset += 32768) {
      encoder.addSlice(
        text,
        offset,
        (offset + 32768).clamp(0, text.length),
        false,
      );
    }
    encoder.close();
    return '$head:$tail:$digest';
  }

  /// Called on a worker. One open file and a digest covering both the bytes
  /// and the cut positions guard against races, stale metadata and old writes.
  static Future<String?> read(
    String path,
    String index,
    RootIsolateToken? root,
  ) async {
    final match = _format.firstMatch(index);
    if (match == null) return null;
    final head = int.parse(match[1]!);
    final tail = int.parse(match[2]!);
    if (head == 0 || head + tail > _maximum) return null;
    if (Platform.isAndroid && root != null) {
      try {
        BackgroundIsolateBinaryMessenger.ensureInitialized(root);
        final bytes = await _channel.invokeMethod<Uint8List>(
          'readProfilePreview',
          {
            'name': File(path).uri.pathSegments.last,
            'head': head,
            'tail': tail,
            'digest': match[3],
          },
        );
        return bytes == null ? null : utf8.decode(bytes);
      } on MissingPluginException {
        // Older platform hosts still use the same bounded reader below.
      } on PlatformException {
        return null;
      }
    }
    final file = File(path).openSync();
    try {
      final size = file.lengthSync();
      if (size > ProfileDownload.maxBytes || size <= head + tail) return null;
      final bytes = Uint8List(head + tail + 3);
      final block = Uint8List(65536);
      late Digest digest;
      final hash = sha256.startChunkedConversion(
        ChunkedConversionSink<Digest>.withCallback((d) => digest = d.single),
      )..add(ascii.encode('$head:$tail:'));
      if (file.readIntoSync(bytes, 0, head) != head) return null;
      hash.addSlice(bytes, 0, head, false);
      bytes.setAll(head, const [32, 91, 93]); // " []"
      var remaining = size - head - tail;
      while (remaining > 0) {
        final count = file.readIntoSync(
          block,
          0,
          remaining.clamp(0, block.length),
        );
        if (count == 0) return null;
        hash.addSlice(block, 0, count, false);
        remaining -= count;
      }
      if (file.readIntoSync(bytes, head + 3) != tail ||
          file.readByteSync() != -1) {
        return null;
      }
      hash.addSlice(bytes, head + 3, bytes.length, true);
      return '$digest' == match[3] ? utf8.decode(bytes) : null;
    } finally {
      file.closeSync();
    }
  }
}
