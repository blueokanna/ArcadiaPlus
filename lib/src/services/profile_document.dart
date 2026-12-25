import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import '../utils/platform_utils.dart';
import 'profile_download.dart';

class ProfileDocument {
  final String name;
  final String content;
  final String source;
  const ProfileDocument(this.name, this.content, this.source);

  static const channel = MethodChannel('com.arcadiaplus/profile_documents');

  static Future<ProfileDocument?> pick({bool? harmony}) async {
    final file = await _pick(harmony: harmony, module: false);
    return file == null ? null : _decode(file.name, file.bytes, file.source);
  }

  static Future<Uint8List?> pickModule({bool? harmony}) async {
    final file = await _pick(harmony: harmony, module: true);
    if (file == null) return null;
    if (file.bytes.length > 4 << 20 || file.bytes.isEmpty) {
      throw const FormatException('Invalid module size');
    }
    return file.bytes;
  }

  static Future<({String name, Uint8List bytes, String source})?> _pick({
    bool? harmony,
    required bool module,
  }) async {
    final limit = module ? 4 << 20 : ProfileDownload.maxBytes;
    if (harmony ?? PlatformUtils.isOHOS) {
      final result = await channel.invokeListMethod<Object?>(
        module ? 'pickModule' : 'pick',
      );
      if (result == null) return null;
      if (result case [String name, Uint8List bytes]) {
        return (name: name, bytes: bytes, source: 'file');
      }
      throw const FormatException('Invalid document response');
    }
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: module ? ['wasm'] : ['yaml', 'yml', 'json', 'txt'],
    );
    if (file == null) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.readAsByteStream()) {
      if (chunk.length > limit - bytes.length) {
        throw PlatformException(code: 'limit');
      }
      bytes.add(chunk);
    }
    return (
      name: file.name,
      bytes: bytes.takeBytes(),
      source: file.path ?? 'file',
    );
  }

  static ProfileDocument _decode(String name, Uint8List bytes, String source) {
    if (bytes.length > ProfileDownload.maxBytes) {
      throw PlatformException(code: 'limit');
    }
    if (bytes.isEmpty) throw const FormatException('Empty file');
    final title = name
        .replaceFirst(RegExp(r'\.(ya?ml|json|txt)$', caseSensitive: false), '')
        .trim();
    return ProfileDocument(
      title.isEmpty ? 'Profile' : title,
      utf8.decode(bytes),
      source,
    );
  }
}
