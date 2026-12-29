import 'dart:async';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';
import 'package:arcadiaplus/src/theme/app_motion.dart';

import '../widgets/fluid_page.dart';
import 'app_lifecycle.dart';
import 'platform_utils.dart';

/// Shared motion tokens and optional platform feedback. Press physics lives in
/// SpringPress; color and decoration transitions use bounded Material curves.
abstract final class AnimationUtils {
  static const curveEmphasized = AppMotion.curve;
  static const curveStandard = AppMotion.standardCurve;
  static const stateChangeCurve = AppMotion.standardCurve;
  static const durationMedium2 = AppMotion.standard;
  static bool _hapticEnabled = false;
  static const _appearance = MethodChannel('com.arcadiaplus/appearance');
  static final _feedbackClock = Stopwatch()..start();
  static int _lastFeedback = -1000;

  static void setHapticEnabled(bool enabled) => _hapticEnabled = enabled;
  static bool get hapticsEnabled =>
      _hapticEnabled && PlatformUtils.supportsHaptics;

  static void lightHaptic() => _feedback('selection');
  static void mediumHaptic() => _feedback('action');
  static void selectionHaptic() => _feedback('selection');
  static void scrollHaptic() => _feedback('scroll');

  static ValueChanged<T>? withSelectionFeedback<T>(ValueChanged<T>? change) {
    if (change == null) return null;
    return (value) {
      selectionHaptic();
      change(value);
    };
  }

  static void _feedback(String kind) {
    if (!hapticsEnabled || !AppLifecycle.instance.isActive) return;
    final now = _feedbackClock.elapsedMilliseconds;
    if (now - _lastFeedback < (kind == 'scroll' ? 95 : 55)) return;
    _lastFeedback = now;
    unawaited(_sendFeedback(kind));
  }

  static Future<void> _sendFeedback(String kind) async {
    try {
      await _appearance.invokeMethod<void>('feedback', kind);
    } on MissingPluginException {
      // The platform host has no haptics channel.
    } on PlatformException {
      // Input stays responsive even if the device declines the effect.
    }
  }
}

class StaggeredListItem extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration delay;
  final Duration duration;
  final Curve curve;
  final Offset slideOffset;

  const StaggeredListItem({
    super.key,
    required this.child,
    required this.index,
    this.delay = const Duration(milliseconds: 50),
    this.duration = AppMotion.standard,
    this.curve = AppMotion.curve,
    this.slideOffset = const Offset(0, 0.04),
  });

  @override
  State<StaggeredListItem> createState() => _StaggeredListItemState();
}

class _StaggeredListItemState extends State<StaggeredListItem>
    with SingleTickerProviderStateMixin {
  AnimationController? _standalone;
  Animation<double>? _shared;
  bool _enabled = true;
  bool _entered = false;

  Duration get _delay => Duration(
    microseconds: (widget.delay.inMicroseconds * widget.index).clamp(0, 80000),
  );

  void _sync() {
    if (!_enabled ||
        _shared != null ||
        widget.index >= 8 ||
        widget.duration <= Duration.zero) {
      _standalone?.value = 1;
      _entered = true;
      return;
    }
    final duration = widget.duration + _delay;
    if (!_entered) {
      _entered = true;
      _standalone = AnimationController(vsync: this, duration: duration)
        ..forward();
    } else {
      _standalone?.duration = duration;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shared = FluidPage.sectionAnimationOf(context);
    _enabled = AppMotion.enabled(context);
    _sync();
  }

  @override
  void didUpdateWidget(StaggeredListItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _standalone?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final clock = _shared ?? _standalone;
    Animation<double> progress = const AlwaysStoppedAnimation(1);
    if (clock != null &&
        _enabled &&
        widget.index < 8 &&
        widget.duration > Duration.zero) {
      final interval = _shared != null
          ? Interval(widget.index.clamp(0, 7) * .025, 1)
          : Interval(
              _delay.inMicroseconds / (_delay + widget.duration).inMicroseconds,
              1,
              curve: widget.curve,
            );
      progress = clock.drive(CurveTween(curve: interval));
    }
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: widget.slideOffset,
          end: Offset.zero,
        ).animate(progress),
        child: widget.child,
      ),
    );
  }
}
