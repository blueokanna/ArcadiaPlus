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
  // At sigma >= 8 the extra source detail is removed by the blur. Keep a
  // separate 1 MiB RGBA ceiling for blurred images during cache trims.
  static const smallExtent = 512;
  static const blurredExtent = 768;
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
  ) {
    final stream = OneFrameImageStreamCompleter(
      readFrame(key.path, key.extent).then((image) => ImageInfo(image: image)),
    );
    // The preview and the window share a live frame. Once both move to
    // another resolution or background, discard just this decoded variant.
    // A pending load is owned by ImageCache until it completes or is cleared.
    stream.addOnLastListenerRemovedCallback(() {
      final cache = PaintingBinding.instance.imageCache;
      if (cache.statusForKey(key).keepAlive) {
        cache.evict(key, includeLive: false);
      }
    });
    return stream;
  }

  static Future<ui.Image> readFrame(String path, int extent) async {
    final file = File(path);
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file) {
      throw const FormatException('Wallpaper file is unavailable');
    }
    _checkLength(stat.size);
    // The engine opens the file off the UI thread. Avoid retaining a second
    // copy in a Dart byte array. decodeFrame checks the actual buffer again.
    return decodeFrame(
      await ui.ImmutableBuffer.fromFilePath(file.path),
      extent,
    );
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
