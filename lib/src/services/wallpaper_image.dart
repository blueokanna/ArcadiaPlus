import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// The same decode limits apply to imports, legacy files and palette sampling.
class WallpaperImage extends ImageProvider<WallpaperImage> {
  const WallpaperImage(this.path, this.extent);

  static const maxEncodedBytes = 16 << 20;
  static const maxSourcePixels = 16 << 20;
  static const maxSourceExtent = 8192;
  static const smallExtent = 768;
  static const blurredExtent = 1024;
  static const sharpExtent = 1536;

  final String path;
  final int extent;

  @override
  Future<WallpaperImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    WallpaperImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    readFrame(key.path, key.extent).then((image) => ImageInfo(image: image)),
  );

  static Future<ui.Image> readFrame(String path, int extent) async {
    final file = File(path);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw const FormatException('Wallpaper file is unavailable');
    }
    _checkLength(stat.size);
    final reader = await file.open();
    late final Uint8List bytes;
    try {
      final length = await reader.length();
      _checkLength(length);
      bytes = await reader.read(length);
    } finally {
      await reader.close();
    }
    return decodeFrame(await ui.ImmutableBuffer.fromUint8List(bytes), extent);
  }

  /// Takes ownership of [buffer] and returns exactly one frame.
  static Future<ui.Image> decodeFrame(
    ui.ImmutableBuffer buffer,
    int extent,
  ) async {
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      _checkLength(buffer.length);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = descriptor.width;
      final height = descriptor.height;
      if (width < 1 ||
          height < 1 ||
          math.max(width, height) > maxSourceExtent ||
          width * height > maxSourcePixels) {
        throw const FormatException('Wallpaper dimensions exceed the limit');
      }
      final scale = math.min(
        1.0,
        extent.clamp(1, sharpExtent) / math.max(width, height),
      );
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (width * scale).round()),
        targetHeight: math.max(1, (height * scale).round()),
      );
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static void _checkLength(int bytes) {
    if (bytes <= 0 || bytes > maxEncodedBytes) {
      throw const FormatException(
        'Wallpaper file exceeds the encoded size limit or is empty',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WallpaperImage && other.path == path && other.extent == extent;

  @override
  int get hashCode => Object.hash(path, extent);
}
