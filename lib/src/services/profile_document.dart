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
    final file = await LocalImportFile.open(
      type: FileType.custom,
      harmonyMethod: 'pick',
      harmony: harmony,
      extensions: const ['yaml', 'yml', 'json', 'jsonc', 'txt', 'ovpn', 'conf'],
      limitFor: (_) => ProfileDownload.maxBytes,
    );
    if (file == null) return null;
    final content = await file.stream.transform(utf8.decoder).join();
    if (content.isEmpty) throw const FormatException('Empty file');
    final title = file.name
        .replaceFirst(
          RegExp(r'\.(ya?ml|jsonc?|txt|ovpn|conf)$', caseSensitive: false),
          '',
        )
        .trim();
    return ProfileDocument(
      title.isEmpty ? 'Profile' : title,
      content,
      file.source,
    );
  }

  static Future<Uint8List?> pickModule({bool? harmony}) async {
    final file = await _pickModule(harmony: harmony);
    if (file == null) return null;
    if (file.bytes.length > 4 << 20 || file.bytes.isEmpty) {
      throw const FormatException('Invalid module size');
    }
    return file.bytes;
  }

  static Future<Uint8List?> pickPolicy({bool reviewed = false}) async {
    final file = await _pickModule(reviewed: reviewed);
    if (file == null) return null;
    return file.bytes;
  }

  static Future<String?> pickRules({bool? harmony}) async {
    final file = await LocalImportFile.open(
      // Document providers may not declare a MIME type for .sgmodule or .plugin.
      type: FileType.any,
      harmonyMethod: 'pickRules',
      harmony: harmony,
      limitFor: (_) => 2 << 20,
    );
    return file?.stream.transform(utf8.decoder).join();
  }

  static Future<({String name, Uint8List bytes, String source})?> _pickModule({
    bool? harmony,
    bool reviewed = false,
  }) async {
    int limitFor(String name) {
      if (!name.toLowerCase().endsWith('.wasm')) {
        throw const FormatException('Expected a .wasm policy file');
      }
      return (reviewed ? 16 : 4) << 20;
    }

    return LocalImportFile.pick(
      harmony: harmony,
      harmonyMethod: 'pickModule',
      limitFor: limitFor,
      type: FileType.custom,
      extensions: const ['wasm'],
    );
  }
}
