import 'dart:async';
import 'dart:io' show ProcessInfo;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'platform_utils.dart';

/// The release gate measures the whole process. Runtime limits only govern
/// allocations owned by the app and caches exposed by the rendering backend.
abstract final class AppMemoryPolicy {
  static const processBudgetBytes = 300000000;
  static const softBudgetBytes = 135 << 20;
  static const _criticalBytes = 270000000;
  static const _recoveryBytes = 120 << 20;
  static const _criticalRecoveryBytes = 240000000;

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
  static final constrained = ValueNotifier<bool>(false);
  static bool _mobile = false;
  static bool _reduced = false;
  static bool _started = false;
  static Timer? _monitor;

  static void start() {
    if (_started) return;
    _started = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(_observer);
    configure(PaintingBinding.instance.imageCache);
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
    if (_monitor != null) return;
    final cache = PaintingBinding.instance.imageCache;
    sample(cache, currentResidentBytes);
    _monitor = Timer.periodic(
      const Duration(seconds: 5),
      (_) => sample(cache, currentResidentBytes),
    );
  }

  static void stop() {
    _monitor?.cancel();
    _monitor = null;
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(_observer);
    _started = false;
  }

  // Separate entry and recovery thresholds prevent repeated decodes while the
  // working set hovers near a boundary. The high-water mark never drives trims.
  static void sample(ImageCache cache, int? rss, {bool pressure = false}) {
    if (rss == null && !pressure) return;
    final current = rss ?? _criticalBytes;
    final critical =
        pressure ||
        current >=
            (constrained.value ? _criticalRecoveryBytes : _criticalBytes);
    final reduced =
        critical || current >= (_reduced ? _recoveryBytes : softBudgetBytes);
    if (critical != constrained.value || reduced != _reduced) {
      _reduced = reduced;
      _applyLimits(cache, critical);
      constrained.value = critical;
    }
    if (pressure) {
      releaseImageCache(cache);
    } else {
      maintain(cache);
    }
  }

  static void _applyLimits(ImageCache cache, bool critical) {
    final normal = _mobile ? 6 : 12;
    final mib = critical ? 1 : (_reduced ? normal ~/ 2 : normal);
    cache.maximumSizeBytes = mib << 20;
    cache.maximumSize = critical
        ? 8
        : (_mobile ? 32 : 64) ~/ (_reduced ? 2 : 1);
    if (_started && !ui.ImageFilter.isShaderFilterSupported) {
      // This channel controls Skia's resource cache. Impeller owns its pools.
      final resourceMiB = (critical ? 12 : 4 * mib).clamp(12, 32);
      unawaited(_limitSkiaCache(resourceMiB << 20));
    }
  }

  static Future<void> _limitSkiaCache(int bytes) async {
    try {
      await SystemChannels.skia.invokeMethod<bool>(
        'Skia.setResourceCacheMaxBytes',
        bytes,
      );
    } on MissingPluginException {
      // Some platform embedders omit the Skia channel.
    } on PlatformException catch (error) {
      debugPrint('Skia resource cache: $error');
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
    _mobile =
        target == TargetPlatform.android ||
        target == TargetPlatform.iOS ||
        PlatformUtils.isOHOS;
    _reduced = false;
    constrained.value = false;
    _applyLimits(cache, false);
    maintain(cache);
  }
}

class _MemoryObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    AppMemoryPolicy.sample(
      PaintingBinding.instance.imageCache,
      null,
      pressure: true,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppMemoryPolicy._syncMonitor(state);
  }
}
