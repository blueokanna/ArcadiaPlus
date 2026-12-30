import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// One cold decode in a fresh Flutter process. The Python driver passes both
/// provider versions to the same AOT executable and alternates process order.
Future<void> measureWallpaper(
  ImageProvider provider, {
  required int extent,
  required double blur,
}) async {
  try {
    if (!kReleaseMode) throw StateError('Use a Release build');
    final binding = WidgetsFlutterBinding.ensureInitialized();
    runApp(const SizedBox.shrink());
    await binding.endOfFrame;
    final cache = PaintingBinding.instance.imageCache;
    cache.maximumSizeBytes = 12 << 20;
    final initial = ProcessInfo.maxRss;
    final frames = <int>{};
    final ready = Completer<void>();

    Widget view(int index) {
      final image = Image(
        image: provider,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.low,
        excludeFromSemantics: true,
        frameBuilder: (_, child, frame, _) {
          if (frame != null && frames.add(index) && frames.length == 2) {
            ready.complete();
          }
          return child;
        },
        errorBuilder: (_, error, stack) {
          if (!ready.isCompleted) ready.completeError(error, stack);
          return const SizedBox.shrink();
        },
      );
      if (blur == 0) return image;
      return ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: ui.TileMode.clamp,
        ),
        child: image,
      );
    }

    runApp(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          fit: StackFit.expand,
          children: [
            view(0),
            Center(child: SizedBox(width: 380, height: 220, child: view(1))),
          ],
        ),
      ),
    );
    await ready.future.timeout(const Duration(seconds: 15));
    await binding.endOfFrame;
    await binding.endOfFrame;
    final decoded = cache.currentSizeBytes;
    if (cache.liveImageCount != 1 || decoded != extent * extent * 4) {
      throw StateError('The two views must share a single decoded frame');
    }
    final peak = ProcessInfo.maxRss;
    runApp(const SizedBox.shrink());
    await binding.endOfFrame;
    await binding.endOfFrame;
    if (cache.liveImageCount != 0) throw StateError('Listener still attached');
    final sample = {
      'initialPeakRssBytes': initial,
      'peakRssBytes': peak,
      'peakGrowthBytes': peak - initial,
      'decodedBytes': decoded,
      'cachedAfterReleaseBytes': cache.currentSizeBytes,
    };
    stdout.writeln('ARCADIA_DECODE ${jsonEncode(sample)}');
    await stdout.flush();
    exit(0);
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}
