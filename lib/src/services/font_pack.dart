import 'dart:typed_data';

import 'package:archive/archive.dart';

final class FontCapacityException implements Exception {
  const FontCapacityException();
}

final class FontPack {
  const FontPack._(this.faces);

  final Map<String, List<Uint8List>> faces;
  static const maxFaceBytes = 16 << 20;
  static const maxExpandedBytes = 48 << 20;
  static const _maxFaces = 24;
  static const _maxEntries = 256;
  static final _fontExtension = RegExp(r'\.(ttf|otf)$', caseSensitive: false);

  static FontPack decode(
    Uint8List bytes, {
    int remainingBytes = maxExpandedBytes,
  }) {
    if (bytes.length < 12 || bytes.length > maxFaceBytes) {
      throw const FormatException('Invalid font size');
    }
    final faces = <String, List<Uint8List>>{};
    void add(Uint8List face) {
      final family = _readFamily(face);
      (faces[family] ??= []).add(face);
    }

    if (ByteData.sublistView(bytes).getUint32(0) != 0x504b0304) {
      if (bytes.length > remainingBytes) throw const FontCapacityException();
      add(bytes);
      return FontPack._(faces);
    }

    final directory = ZipDirectory();
    final stream = InputMemoryStream(bytes);
    var entries = 0;
    var count = 0;
    var total = 0;
    for (final entry in directory.headers(stream, verify: true)) {
      if (++entries > _maxEntries) {
        throw const FormatException('Too many ZIP entries');
      }
      final segments = entry.filename.replaceAll('\\', '/').split('/');
      final name = segments.last;
      if (segments.contains('__MACOSX') || name.startsWith('.')) continue;
      if (!_fontExtension.hasMatch(name)) continue;

      final mode = (entry.externalFileAttributes >> 16) & 0xf000;
      final size = entry.uncompressedSize;
      if ((mode != 0 && mode != 0x8000) ||
          entry.generalPurposeBitFlag & 1 != 0 ||
          (entry.compressionMethod != 0 && entry.compressionMethod != 8) ||
          size <= 0 ||
          size > maxFaceBytes ||
          size > maxExpandedBytes - total ||
          ++count > _maxFaces) {
        throw const FormatException('Unsupported font ZIP entry');
      }
      if (size > remainingBytes - total) throw const FontCapacityException();
      total += size;
      final file = entry.file!
        ..verify = true
        ..throwOnError = true;
      final data = file.getStream().toUint8List();
      if (data.length != size) throw const FormatException('Invalid font size');
      add(data);
    }
    if (faces.isEmpty) throw const FormatException('ZIP contains no fonts');
    return FontPack._(faces);
  }

  static String _readFamily(Uint8List face) {
    const invalid = FormatException('Invalid OpenType font');
    if (face.length < 12) throw invalid;
    final data = ByteData.sublistView(face);
    if (data.getUint32(0) case != 0x00010000 && != 0x4f54544f) throw invalid;
    final tableCount = data.getUint16(4);
    final directoryEnd = 12 + tableCount * 16;
    if (tableCount == 0 || tableCount > 256 || directoryEnd > face.length) {
      throw invalid;
    }

    final tables = <int, ByteData>{};
    for (var offset = 12; offset < directoryEnd; offset += 16) {
      final tag = data.getUint32(offset);
      final start = data.getUint32(offset + 8);
      final length = data.getUint32(offset + 12);
      if (start < directoryEnd ||
          start > face.length ||
          length > face.length - start ||
          tables.containsKey(tag)) {
        throw invalid;
      }
      tables[tag] = ByteData.sublistView(face, start, start + length);
    }
    final head = tables[0x68656164];
    final cmap = tables[0x636d6170];
    final maxp = tables[0x6d617870];
    final name = tables[0x6e616d65];
    if (head == null ||
        head.lengthInBytes < 54 ||
        head.getUint32(12) != 0x5f0f3cf5 ||
        cmap == null ||
        cmap.lengthInBytes < 4 ||
        maxp == null ||
        maxp.lengthInBytes < 6 ||
        maxp.getUint16(4) == 0 ||
        name == null ||
        name.lengthInBytes < 6) {
      throw invalid;
    }

    final count = name.getUint16(2);
    final stringOffset = name.getUint16(4);
    if (6 + 12 * count > stringOffset || stringOffset > name.lengthInBytes) {
      throw invalid;
    }
    String? family;
    var priority = -1;
    for (var offset = 6; offset < 6 + 12 * count; offset += 12) {
      final platform = name.getUint16(offset);
      final language = name.getUint16(offset + 4);
      final id = name.getUint16(offset + 6);
      final length = name.getUint16(offset + 8);
      final start = stringOffset + name.getUint16(offset + 10);
      if (start + length > name.lengthInBytes) throw invalid;
      if ((platform != 0 && platform != 3) ||
          (id != 1 && id != 16) ||
          length.isOdd ||
          length == 0 ||
          length > 512) {
        continue;
      }
      final rank = (id == 16 ? 2 : 0) + (language == 0x0409 ? 1 : 0);
      if (rank <= priority) continue;
      final value = String.fromCharCodes([
        for (var i = start; i < start + length; i += 2) name.getUint16(i),
      ]).trim();
      if (value.isNotEmpty) {
        family = value;
        priority = rank;
      }
    }
    if (family == null) throw invalid;
    return family;
  }
}
