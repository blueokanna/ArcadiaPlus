import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import 'local_import_file.dart';
import 'storage_service.dart';
import 'wallpaper_image.dart';

class WallpaperService {
  WallpaperService._();

  static final WallpaperService instance = WallpaperService._();
  static const _appearance = MethodChannel('com.arcadiaplus/appearance');

  Directory get _directory =>
      Directory('${StorageService.instance.dataDirectory}/wallpapers');

  /// Store one normalized frame. The caller owns the returned file until the
  /// wallpaper preference has been committed.
  Future<String?> pickAndStore() async {
    final image = await _pickFrame();
    if (image == null) return null;
    File? destination;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || png.lengthInBytes > WallpaperImage.maxEncodedBytes) {
        throw const FormatException('Cannot store the decoded wallpaper');
      }
      final directory = await _directory.create(recursive: true);
      destination = File(
        '${directory.path}/wallpaper_${DateTime.now().microsecondsSinceEpoch}.png',
      );
      await destination.writeAsBytes(
        png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
      );
      return destination.path;
    } catch (_) {
      if (destination != null) await _delete(destination);
      rethrow;
    } finally {
      image.dispose();
    }
  }

  Future<ui.Image?> _pickFrame() async {
    if (Platform.isAndroid) {
      final path = await _appearance.invokeMethod<String>('pickWallpaper');
      if (path == null) return null;
      try {
        return await WallpaperImage.readFrame(path, WallpaperImage.sharpExtent);
      } finally {
        await _delete(File(path));
      }
    }
    final buffer = await LocalImportFile.pickPhoto(preserveEncoding: true);
    if (buffer == null) return null;
    return WallpaperImage.decodeFrame(buffer, WallpaperImage.sharpExtent);
  }

  Future<bool> isReadable(String path) => File(path).exists();

  Future<void> discard(String path) async {
    for (final extent in const [
      WallpaperImage.smallExtent,
      WallpaperImage.blurredExtent,
      WallpaperImage.sharpExtent,
    ]) {
      await WallpaperImage(path, extent).evict();
    }
    // Older preferences can refer to other paths. Only remove app-owned copies.
    final file = File(path);
    if (file.parent.absolute.uri == _directory.absolute.uri) {
      await _delete(file);
    }
  }

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException catch (error) {
      if (await file.exists()) {
        debugPrint('Cannot remove wallpaper file: $error');
      }
    }
  }
}
