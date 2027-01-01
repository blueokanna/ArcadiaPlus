import 'dart:io' show File;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

import '../utils/bounded_bytes.dart';
import '../utils/platform_utils.dart';

abstract final class LocalImportFile {
  static const documents = MethodChannel('com.arcadiaplus/profile_documents');
  static const maxBytes = 16 << 20;

  static Future<ImmutableBuffer?> pickPhoto({
    bool preserveEncoding = false,
  }) async {
    if (PlatformUtils.isOHOS) {
      final photo = await pick(
        type: FileType.image,
        harmonyMethod: 'pickQrPhoto',
      );
      return photo == null ? null : ImmutableBuffer.fromUint8List(photo.bytes);
    }
    final file = await FilePicker.pickFile(
      type: FileType.image,
      darwinOptions: preserveEncoding
          ? const DarwinOptions(
              assetRepresentationMode: DarwinAssetRepresentationMode.current,
            )
          : const DarwinOptions(),
    );
    if (file == null) return null;
    final length = await file.length();
    if (length != null && length > maxBytes) {
      throw PlatformException(code: 'limit');
    }
    final path = file.path;
    if (path != null && File(path).isAbsolute && length != null) {
      final buffer = await ImmutableBuffer.fromFilePath(path);
      if (buffer.length <= maxBytes) return buffer;
      buffer.dispose();
      throw PlatformException(code: 'limit');
    }
    final bytes = await _collect(_stream(file, maxBytes));
    return ImmutableBuffer.fromUint8List(bytes);
  }

  static Future<({String name, Uint8List bytes, String source})?> pick({
    required FileType type,
    required String harmonyMethod,
    List<String>? extensions,
    bool? harmony,
    int Function(String name)? limitFor,
  }) async {
    final file = await open(
      type: type,
      harmonyMethod: harmonyMethod,
      extensions: extensions,
      harmony: harmony,
      limitFor: limitFor,
    );
    if (file == null) return null;
    return (
      name: file.name,
      bytes: await _collect(file.stream),
      source: file.source,
    );
  }

  static Future<({String name, Stream<List<int>> stream, String source})?>
  open({
    required FileType type,
    required String harmonyMethod,
    List<String>? extensions,
    bool? harmony,
    int Function(String name)? limitFor,
  }) async {
    if (harmony ?? PlatformUtils.isOHOS) {
      final result = await documents.invokeListMethod<Object?>(harmonyMethod);
      if (result == null) return null;
      if (result case [String name, Uint8List bytes]) {
        if (bytes.length > (limitFor?.call(name) ?? maxBytes)) {
          throw PlatformException(code: 'limit');
        }
        return (
          name: name,
          stream: Stream<List<int>>.value(bytes),
          source: 'file',
        );
      }
      throw const FormatException('Invalid document response');
    }

    final file = await FilePicker.pickFile(
      type: type,
      allowedExtensions: extensions,
    );
    if (file == null) return null;
    final limit = limitFor?.call(file.name) ?? maxBytes;
    final length = file.lengthSync();
    if (length != null && length > limit) {
      throw PlatformException(code: 'limit');
    }
    return (
      name: file.name,
      stream: _stream(file, limit),
      source: file.path ?? 'file',
    );
  }

  static Stream<List<int>> _stream(PlatformFile file, int limit) =>
      boundedBytes(
        file.readAsByteStream(),
        limit,
        overflow: PlatformException(code: 'limit'),
      );

  static Future<Uint8List> _collect(Stream<List<int>> stream) async {
    final data = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      data.add(chunk);
    }
    return data.takeBytes();
  }
}
