import 'dart:io' show ProcessInfo;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'platform_utils.dart';

/// Bounds retained decoded images, not process RSS or live render surfaces.
/// Flutter's binding already evicts this cache on OS memory-pressure events.
abstract final class AppMemoryPolicy {
  static const processBudgetBytes = 384000000;

  static int? get peakResidentBytes {
    try {
      final bytes = ProcessInfo.maxRss;
      return bytes > 0 ? bytes : null;
    } on UnsupportedError {
      return null;
    }
  }

  static final _observer = _MemoryObserver();
  static final retainedBytes = ValueNotifier<int>(0);
  static bool _started = false;

  static void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_observer);
  }

  /// Flutter evicts the oldest retained entries as either limit is reached.
  /// Reading the counter never invalidates the cache or schedules a frame.
  static void maintain(ImageCache cache) {
    retainedBytes.value = cache.currentSizeBytes;
  }

  /// Evicts retained decoded images. Live image listeners and native engine
  /// allocations remain owned by their consumers; RSS is not a reclaim count.
  static int releaseImageCache(ImageCache cache) {
    final before = cache.currentSizeBytes;
    cache.clear();
    retainedBytes.value = cache.currentSizeBytes;
    return (before - cache.currentSizeBytes).clamp(0, before);
  }

  static void configure(ImageCache cache, {TargetPlatform? platform}) {
    final target = platform ?? defaultTargetPlatform;
    final mobile =
        target == TargetPlatform.android ||
        target == TargetPlatform.iOS ||
        PlatformUtils.isOHOS;
    cache.maximumSizeBytes = (mobile ? 8 : 16) * 1024 * 1024;
    cache.maximumSize = mobile ? 48 : 96;
    maintain(cache);
  }
}

class _MemoryObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    AppMemoryPolicy.releaseImageCache(PaintingBinding.instance.imageCache);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      AppMemoryPolicy.releaseImageCache(PaintingBinding.instance.imageCache);
    }
  }
}
