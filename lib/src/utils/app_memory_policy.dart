import 'dart:async';
import 'dart:io' show ProcessInfo;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'platform_utils.dart';

typedef ProcessMemory = ({int? residentBytes, int? coreBytes});

/// The release gate measures the whole process. Runtime limits only govern
/// allocations owned by the app and caches exposed by the rendering backend.
abstract final class AppMemoryPolicy {
  static const processBudgetBytes = 300000000;
  static const softBudgetBytes = 135 << 20;
  static const _criticalBytes = 240000000;
  static const _recoveryBytes = 120 << 20;
  static const _criticalRecoveryBytes = 215000000;

  /// Leave room for a large native index while the renderer still owns its
  /// current frame and the engine installs the next configuration.
  static void prepareRuleBuild(int entries) {
    if (entries < 100000) {
      checkHeadroom();
      return;
    }
    // Allow for transient allocations when parsing and installing the index.
    final reserve = 24000000 + (32 * entries).clamp(0, 64000000);
    checkHeadroom(reserveBytes: reserve);
  }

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
  static final _memory = ValueNotifier<ProcessMemory>((
    residentBytes: null,
    coreBytes: null,
  ));
  static ValueListenable<ProcessMemory> get memory => _memory;
  // RSS includes shared libraries and graphics mappings. It is useful for
  // sizing image caches, but cannot tell us that the OS needs GPU resources.
  static final constrained = ValueNotifier<bool>(false);
  static final _pressure = ValueNotifier<bool>(false);
  static ValueListenable<bool> get underPressure => _pressure;
  static int _quietSamples = 0;
  static bool _mobile = false;
  static bool _reduced = false;
  static bool _started = false;
  static Timer? _monitor;
  static int? Function()? _readCore;

  static void start({int? Function()? readCore}) {
    if (_started) return;
    _readCore = readCore;
    _started = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(_observer);
    configure(PaintingBinding.instance.imageCache);
    _syncMonitor(binding.lifecycleState);
  }

  /// Anticipated transient allocations can shrink caches. A mapped library
  /// or shared graphics buffer alone must never prevent a service start.
  static void checkHeadroom({int reserveBytes = 0}) {
    if (!_started) return;
    final resident = currentResidentBytes;
    if (_monitor != null && resident != null) {
      _applySample(
        PaintingBinding.instance.imageCache,
        resident + reserveBytes,
      );
    }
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
    void measure() {
      final rss = currentResidentBytes;
      int? core;
      try {
        core = _readCore?.call();
      } catch (_) {
        // Native loading can be retried independently of the process sampler.
      }
      sample(cache, rss);
      _memory.value = (residentBytes: rss, coreBytes: core);
    }

    measure();
    _monitor = Timer.periodic(const Duration(seconds: 3), (_) => measure());
  }

  static void stop() {
    _monitor?.cancel();
    _monitor = null;
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(_observer);
    _started = false;
    _readCore = null;
    _memory.value = (residentBytes: null, coreBytes: null);
  }

  // Separate entry and recovery thresholds prevent repeated decodes while the
  // working set hovers near a boundary. The high-water mark never drives trims.
  static void sample(ImageCache cache, int? rss, {bool pressure = false}) {
    // Resume expensive effects after two visible sampling intervals without
    // another OS warning, even if the process has a large shared working set.
    if (pressure) {
      _quietSamples = 0;
      _pressure.value = true;
    } else if (_pressure.value && ++_quietSamples >= 2) {
      _pressure.value = false;
    }
    _applySample(cache, rss, pressure: pressure);
  }

  static void _applySample(
    ImageCache cache,
    int? rss, {
    bool pressure = false,
  }) {
    if (rss == null && !pressure) return;
    final current = rss ?? _criticalBytes;
    final critical =
        pressure ||
        current >=
            (constrained.value ? _criticalRecoveryBytes : _criticalBytes);
    final reduced =
        critical || current >= (_reduced ? _recoveryBytes : softBudgetBytes);
    final entering = critical && !constrained.value;
    if (critical != constrained.value || reduced != _reduced) {
      _reduced = reduced;
      _applyLimits(cache, critical);
      constrained.value = critical;
    }
    if (pressure || entering) {
      releaseImageCache(cache);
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

  /// Evicts retained decoded images. Live image listeners and native engine
  /// allocations remain owned by their consumers; RSS is not a reclaim count.
  static int releaseImageCache(ImageCache cache) {
    final before = cache.currentSizeBytes;
    cache.clear();
    return before - cache.currentSizeBytes;
  }

  static void configure(ImageCache cache, {TargetPlatform? platform}) {
    final target = platform ?? defaultTargetPlatform;
    _mobile =
        target == TargetPlatform.android ||
        target == TargetPlatform.iOS ||
        PlatformUtils.isOHOS;
    _reduced = false;
    _quietSamples = 0;
    _pressure.value = false;
    constrained.value = false;
    _applyLimits(cache, false);
  }
}

class _MemoryObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    final cache = PaintingBinding.instance.imageCache;
    // Android also reports TRIM_MEMORY_UI_HIDDEN on this channel, for
    // example while the document picker covers the app. Drop cached images
    // without starting a new period of reduced effects on the next resume.
    if (AppMemoryPolicy._monitor == null) {
      AppMemoryPolicy.releaseImageCache(cache);
      return;
    }
    AppMemoryPolicy.sample(cache, null, pressure: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppMemoryPolicy._syncMonitor(state);
  }
}
