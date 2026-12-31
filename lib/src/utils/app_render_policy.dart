import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Optional decoration yields to sustained frame pressure. Input, scroll
/// physics, route commits and traffic polling keep their own cadence.
abstract final class AppRenderPolicy {
  // Keep producing occasional frame timings even when the rest of the page
  // is idle. Stopping every animation can leave the meter unable to recover.
  static const limitedInterval = Duration(milliseconds: 100);

  static final _observer = _RenderObserver();
  static final _limited = ValueNotifier(false);
  static ValueListenable<bool> get limited => _limited;
  static bool _listening = false;
  static bool _started = false;
  static FrameLoadMeter _meter = FrameLoadMeter();

  static void start() {
    if (_started) return;
    _started = true;
    final binding = WidgetsBinding.instance;
    binding.addObserver(_observer);
    _updateVisibility(binding.lifecycleState);
  }

  static void stop() {
    if (!_started) return;
    WidgetsBinding.instance.removeObserver(_observer);
    _updateVisibility(AppLifecycleState.detached);
    _started = false;
    _meter = FrameLoadMeter();
    _limited.value = false;
  }

  static void _updateVisibility(AppLifecycleState? state) {
    final visible =
        state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    if (visible == _listening) return;
    _listening = visible;
    final binding = SchedulerBinding.instance;
    if (visible) {
      binding.addTimingsCallback(_measure);
    } else {
      binding.removeTimingsCallback(_measure);
      _meter.clearWindow();
    }
  }

  static void _measure(List<FrameTiming> frames) {
    final rate =
        WidgetsBinding
            .instance
            .platformDispatcher
            .implicitView
            ?.display
            .refreshRate ??
        60;
    for (final frame in frames) {
      _meter.add(
        build: frame.buildDuration.inMicroseconds,
        raster: frame.rasterDuration.inMicroseconds,
        time: frame.timestampInMicroseconds(FramePhase.rasterFinish),
        refreshRate: rate,
      );
    }
    _limited.value = _meter.limited;
  }
}

class _RenderObserver with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      AppRenderPolicy._updateVisibility(state);
}

/// Fixed-size accounting for renderer reports, independent of their batch size.
@visibleForTesting
class FrameLoadMeter {
  static const _window = 32;
  double _rate = 0;
  int _frames = 0, _overBudget = 0, _windows = 0, _limitedSince = 0;
  bool limited = false;

  void clearWindow() {
    _frames = 0;
    _overBudget = 0;
    _windows = 0;
  }

  void add({
    required int build,
    required int raster,
    required int time,
    required double refreshRate,
  }) {
    final rate = refreshRate.isFinite && refreshRate >= 24 ? refreshRate : 60.0;
    if (rate != _rate) {
      _rate = rate;
      clearWindow();
    }
    final budget = Duration.microsecondsPerSecond / rate;
    if (build > budget || raster > budget) _overBudget++;
    if (++_frames != _window) return;
    final over = _overBudget;
    _frames = _overBudget = 0;
    if (limited) {
      // Require both headroom and a long enough stay to avoid oscillations.
      _windows = over <= 3 ? _windows + 1 : 0;
      if (_windows >= 3 && time - _limitedSince >= 4000000) {
        limited = false;
        _windows = 0;
      }
    } else {
      _windows = over >= 12 ? _windows + 1 : 0;
      if (_windows >= 2) {
        limited = true;
        _limitedSince = time;
        _windows = 0;
      }
    }
  }
}
