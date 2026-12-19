import 'dart:async';
import 'dart:io' show ProcessInfo;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'platform_utils.dart';

/// Bounds retained decoded images, not process RSS or live render surfaces.
/// Flutter's binding already evicts this cache on OS memory-pressure events.
abstract final class AppMemoryPolicy {
  /// Release-process RSS budget used by the benchmark and diagnostics.
  /// Flutter cannot impose a hard RSS limit on all native allocations, so the
  /// policy aggressively releases app-owned caches as the soft threshold is
  /// approached and reports the actual peak to the validation script.
  static const processBudgetBytes = 150 * 1024 * 1024;
  static const softBudgetBytes = 135 * 1024 * 1024;

  static int? get currentResidentBytes {
    try {
      final bytes = ProcessInfo.currentRss;
      return bytes > 0 ? bytes : null;
    } on UnsupportedError {
      return null;
    }
  }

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
  static Timer? _monitor;

  static void start() {
    if (_started) return;
    _started = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(_observer);
    _syncMonitor(binding.lifecycleState);
  }

  static void _syncMonitor(AppLifecycleState? state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _monitor?.cancel();
      _monitor = null;
      releaseImageCache(PaintingBinding.instance.imageCache);
      return;
    }
    _monitor ??= Timer.periodic(
      const Duration(seconds: 5),
      (_) => _trimIfNeeded(PaintingBinding.instance.imageCache),
    );
  }

  static void stop() {
    _monitor?.cancel();
    _monitor = null;
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(_observer);
    _started = false;
  }

  static void _trimIfNeeded(ImageCache cache) {
    if (cache.currentSizeBytes == 0) return;
    final current = currentResidentBytes;
    if (current != null && current >= softBudgetBytes) {
      releaseImageCache(cache);
    }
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
    cache.maximumSizeBytes = (mobile ? 6 : 12) * 1024 * 1024;
    cache.maximumSize = mobile ? 32 : 64;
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
    AppMemoryPolicy._syncMonitor(state);
  }
}
