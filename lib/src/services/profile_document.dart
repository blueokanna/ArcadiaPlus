import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import 'local_import_file.dart';
import 'profile_download.dart';

class ProfileDocument {
  final String name;
  final String content;
  final String source;
  const ProfileDocument(this.name, this.content, this.source);

  static const channel = LocalImportFile.documents;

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

  static Future<({Uint8List bytes, bool javascript})?> pickPolicy({
    bool reviewed = false,
  }) async {
    final file = await _pick(module: true, allowJs: true, reviewed: reviewed);
    if (file == null) return null;
    if (file.bytes.isEmpty) throw const FormatException('Empty policy file');
    return (
      bytes: file.bytes,
      javascript: file.name.toLowerCase().endsWith('.js'),
    );
  }

  static Future<String?> pickRules({bool? harmony}) async {
    final file = await _pick(module: false, harmony: harmony, rules: true);
    return file == null ? null : utf8.decode(file.bytes);
  }

  static Future<({String name, Uint8List bytes, String source})?> _pick({
    bool? harmony,
    required bool module,
    bool allowJs = false,
    bool reviewed = false,
    bool rules = false,
  }) async {
    int limitFor(String name) {
      if (!module) return rules ? 2 << 20 : ProfileDownload.maxBytes;
      if (allowJs && name.toLowerCase().endsWith('.js')) return 1 << 20;
      if (allowJs && !name.toLowerCase().endsWith('.wasm')) {
        throw const FormatException('Expected a .wasm or .js policy file');
      }
      return (reviewed ? 16 : 4) << 20;
    }

    return LocalImportFile.pick(
      harmony: harmony,
      harmonyMethod: module
          ? 'pickModule'
          : rules
          ? 'pickRules'
          : 'pick',
      limitFor: limitFor,
      // Document providers may not declare a MIME type for .sgmodule or .plugin.
      type: rules || allowJs ? FileType.any : FileType.custom,
      extensions: rules || allowJs
          ? null
          : module
          ? ['wasm']
          : ['yaml', 'yml', 'json', 'txt', 'ovpn', 'conf'],
    );
  }

  static ProfileDocument _decode(String name, Uint8List bytes, String source) {
    if (bytes.length > ProfileDownload.maxBytes) {
      throw PlatformException(code: 'limit');
    }
    if (bytes.isEmpty) throw const FormatException('Empty file');
    final title = name
        .replaceFirst(
          RegExp(r'\.(ya?ml|json|txt|ovpn|conf)$', caseSensitive: false),
          '',
        )
        .trim();
    return ProfileDocument(
      title.isEmpty ? 'Profile' : title,
      utf8.decode(bytes),
      source,
    );
  }
}
