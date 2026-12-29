import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_motion.dart';

/// All active spatial springs in this UI isolate sample the same vsync time.
/// Listeners are local to each animated property. Idle controls own no ticker.
class _SpringClock {
  final _active = <_SpringMotionState>{};
  List<_SpringMotionState>? _frameListeners;
  late final _ticker = Ticker(_tick, debugLabel: 'Arcadia spatial motion');
  Duration elapsed = Duration.zero;

  void add(_SpringMotionState motion) {
    if (_active.add(motion)) _frameListeners = null;
    if (!_ticker.isActive) {
      elapsed = Duration.zero;
      _ticker.start();
    }
  }

  void remove(_SpringMotionState motion) {
    if (!_active.remove(motion)) return;
    _frameListeners = null;
    if (_active.isEmpty) _ticker.stop();
  }

  void _tick(Duration time) {
    elapsed = time;
    final listeners = _frameListeners ??= _active.toList(growable: false);
    for (final motion in listeners) {
      motion._sample(time);
    }
  }
}

final _clock = _SpringClock();

class SpringMotion extends StatefulWidget {
  const SpringMotion({
    super.key,
    required this.target,
    required this.builder,
    required this.child,
    this.initialValue,
    this.spring = AppMotion.spatialSpring,
    this.onSettled,
    this.tracking,
  });

  final double target;
  final double? initialValue;
  final SpringDescription spring;
  final Widget Function(Animation<double> position, Widget child) builder;
  final Widget child;
  final VoidCallback? onSettled;

  /// While supplied, this value directly drives the position. Releasing it
  /// resumes the spring from the most recent tracked position.
  final ValueListenable<double>? tracking;

  @override
  State<SpringMotion> createState() => _SpringMotionState();
}

class _SpringMotionState extends State<SpringMotion> {
  ValueNotifier<double>? _value;
  late Animation<double> _position = AlwaysStoppedAnimation(
    widget.initialValue ?? widget.target,
  );
  SpringSimulation? _simulation;
  Duration _start = Duration.zero;
  double _velocity = 0;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    if (widget.tracking != null) _startTracking();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = AppMotion.enabled(context);
    if (widget.tracking == null && (!_enabled || _simulation == null)) {
      _retarget();
    }
  }

  @override
  void didUpdateWidget(SpringMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    final trackingChanged = oldWidget.tracking != widget.tracking;
    if (trackingChanged) {
      oldWidget.tracking?.removeListener(_track);
      if (widget.tracking != null) _startTracking();
    }
    if (widget.tracking != null) return;
    if (trackingChanged ||
        widget.target != oldWidget.target ||
        widget.spring != oldWidget.spring) {
      _retarget();
    }
  }

  void _startTracking() {
    _stop();
    widget.tracking!.addListener(_track);
    _track();
  }

  ValueNotifier<double> _writablePosition() {
    if (_value case final value?) return value;
    final value = _value = ValueNotifier(_position.value);
    _position = Animation.fromValueListenable(value);
    return value;
  }

  void _track() => _writablePosition().value = widget.tracking!.value;

  void _retarget() {
    if (!_enabled || (_position.value == widget.target && _velocity == 0)) {
      _stop();
      if (_value case final value?) {
        value.value = widget.target;
      } else {
        _position = AlwaysStoppedAnimation(widget.target);
      }
      if (widget.onSettled != null) {
        final target = widget.target;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _simulation == null && widget.target == target) {
            widget.onSettled?.call();
          }
        });
      }
      return;
    }
    final position = _position.value;
    _writablePosition();
    _simulation = SpringSimulation(
      widget.spring,
      position,
      widget.target,
      _velocity,
      tolerance: const Tolerance(distance: .001, velocity: .01),
    );
    _clock.add(this);
    _start = _clock.elapsed;
  }

  void _sample(Duration time) {
    final simulation = _simulation;
    if (simulation == null) return;
    final seconds =
        (time - _start).inMicroseconds / Duration.microsecondsPerSecond;
    if (simulation.isDone(seconds)) {
      _stop();
      _value!.value = widget.target;
      widget.onSettled?.call();
    } else {
      _velocity = simulation.dx(seconds);
      _value!.value = simulation.x(seconds);
    }
  }

  void _stop() {
    _clock.remove(this);
    _simulation = null;
    _velocity = 0;
  }

  @override
  void dispose() {
    widget.tracking?.removeListener(_track);
    _stop();
    _value?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_position, widget.child);
}
