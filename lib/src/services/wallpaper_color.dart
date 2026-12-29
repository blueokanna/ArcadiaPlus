import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';

import 'wallpaper_image.dart';

abstract final class WallpaperColor {
  static const _platform = MethodChannel('com.arcadiaplus/appearance');
  static ({String path, DateTime modified, int size, ui.Color? color})?
  _sampled;

  /// Read desktop colours on demand. On platforms without wallpaper access,
  /// the picture selected in ArcadiaPlus can supply the palette.
  static Future<ui.Color?> read(String? appWallpaperPath) async {
    if (Platform.isAndroid) {
      try {
        final value = await _platform.invokeMethod<int>('wallpaperColor');
        if (value != null) return ui.Color(value);
      } on PlatformException {
        // The system did not supply colours for this wallpaper.
      } on MissingPluginException {
        // An older platform host can still sample an app wallpaper.
      }
    }
    final desktopPath = await _desktopWallpaper();
    if (desktopPath != null) {
      final color = await _sample(desktopPath);
      if (color != null) return color;
    }
    return appWallpaperPath == null ? null : _sample(appWallpaperPath);
  }

  static Future<String?> _desktopWallpaper() async {
    try {
      if (Platform.isMacOS) {
        return await _platform.invokeMethod<String>('wallpaperPath');
      }
      if (Platform.isWindows) {
        final registry = await Process.run('reg.exe', [
          'query',
          r'HKCU\Control Panel\Desktop',
          '/v',
          'Wallpaper',
        ]).timeout(const Duration(seconds: 2));
        if (registry.exitCode != 0) return null;
        return RegExp(
          r'^\s*Wallpaper\s+REG_(?:EXPAND_)?SZ\s+([A-Za-z]:[^\r\n]+)',
          caseSensitive: false,
          multiLine: true,
        ).firstMatch(registry.stdout.toString())?.group(1)?.trim();
      }
      if (Platform.isLinux) {
        final background = await Process.run('gsettings', [
          'get',
          'org.gnome.desktop.background',
          'picture-uri',
        ]).timeout(const Duration(seconds: 2));
        if (background.exitCode != 0) return null;
        final uri = Uri.tryParse(
          background.stdout.toString().trim().replaceAll(RegExp(r"^'|'$"), ''),
        );
        if (uri?.scheme == 'file' && uri!.host.isEmpty) return uri.toFilePath();
      }
    } on Exception {
      return null;
    }
    return null;
  }

  static Future<ui.Color?> _sample(String path) async {
    ui.Image? thumbnail;
    try {
      final file = await File(path).stat();
      if (file.type != FileSystemEntityType.file) {
        return null;
      }
      final cached = _sampled;
      if (cached != null &&
          cached.path == path &&
          cached.modified == file.modified &&
          cached.size == file.size) {
        return cached.color;
      }
      thumbnail = await WallpaperImage.readFrame(path, 32);
      final pixels = await thumbnail.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) return null;
      final color = _dominantColor(
        pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
      );
      _sampled = (
        path: path,
        modified: file.modified,
        size: file.size,
        color: color,
      );
      return color;
    } on Exception {
      return null;
    } finally {
      thumbnail?.dispose();
    }
  }

  static ui.Color? _dominantColor(Uint8List pixels) {
    // Fixed-size histogram of the thumbnail. Retain the actual mean of the
    // winning bucket and favour chromatic colours over grey backgrounds.
    final buckets = Uint32List(512 * 4);
    for (var i = 0; i + 3 < pixels.length; i += 4) {
      if (pixels[i + 3] < 128) continue;
      final r = pixels[i], g = pixels[i + 1], b = pixels[i + 2];
      final bucket = (((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)) * 4;
      buckets[bucket]++;
      buckets[bucket + 1] += r;
      buckets[bucket + 2] += g;
      buckets[bucket + 3] += b;
    }
    var best = 0;
    ui.Color? seed;
    for (var i = 0; i < buckets.length; i += 4) {
      final count = buckets[i];
      if (count == 0) continue;
      final r = buckets[i + 1] ~/ count;
      final g = buckets[i + 2] ~/ count;
      final b = buckets[i + 3] ~/ count;
      final maximum = math.max(r, math.max(g, b));
      final minimum = math.min(r, math.min(g, b));
      final score = count * (255 + maximum - minimum);
      if (score > best) {
        best = score;
        seed = ui.Color.fromARGB(255, r, g, b);
      }
    }
    return seed;
  }
}
