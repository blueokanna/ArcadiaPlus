import 'package:flutter/widgets.dart';

import '../theme/app_motion.dart';
import '../utils/app_memory_policy.dart';
import '../utils/navigation.dart';
import '../utils/route_page_state.dart';
import 'fluid_page.dart';
import 'motion_translation.dart';
import 'spring_motion.dart';

/// Keeps a destination mounted through its exit. Returning to it mid-flight
/// reverses the same surface, including its scroll position and spring velocity.
class DestinationTransition extends StatefulWidget {
  const DestinationTransition({
    super.key,
    required this.destination,
    required this.child,
  });

  final AppDestination destination;
  final Widget child;

  @override
  State<DestinationTransition> createState() => _DestinationTransitionState();
}

class _DestinationTransitionState extends State<DestinationTransition> {
  late final _children = {widget.destination: widget.child};
  bool _firstEntrance = true;
  double _direction = 1;
  bool _enabled = true;

  @override
  void initState() {
    super.initState();
    AppMemoryPolicy.constrained.addListener(_trimOutgoing);
  }

  void _trimOutgoing() {
    if (AppMemoryPolicy.constrained.value && _children.length > 1) {
      setState(
        () => _children.removeWhere((key, _) => key != widget.destination),
      );
    }
  }

  @override
  void dispose() {
    AppMemoryPolicy.constrained.removeListener(_trimOutgoing);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = AppMotion.enabled(context);
    if (!_enabled || AppMemoryPolicy.constrained.value) {
      _children.removeWhere((key, _) => key != widget.destination);
    }
  }

  @override
  void didUpdateWidget(DestinationTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.destination != oldWidget.destination) {
      _firstEntrance = false;
      // During rapid navigation only the two surfaces participating in this
      // transition need to paint. Keep both keys for a mid-flight reversal.
      _children.removeWhere(
        (key, _) => key != oldWidget.destination && key != widget.destination,
      );
      _direction = widget.destination.index > oldWidget.destination.index
          ? 1
          : -1;
    }
    _children[widget.destination] = widget.child;
    if (!_enabled || AppMemoryPolicy.constrained.value) {
      _children.removeWhere((key, _) => key != widget.destination);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final entry in _children.entries)
          _DestinationSurface(
            key: ValueKey(entry.key),
            active: entry.key == widget.destination,
            firstEntrance: _firstEntrance,
            direction: _direction,
            onExited: () {
              if (mounted && entry.key != widget.destination) {
                setState(() => _children.remove(entry.key));
              }
            },
            child: PageStorage(
              bucket: RoutePageState.forPath(entry.key.path),
              child: entry.value,
            ),
          ),
      ],
    );
  }
}

class _DestinationSurface extends StatefulWidget {
  const _DestinationSurface({
    super.key,
    required this.active,
    required this.firstEntrance,
    required this.direction,
    required this.onExited,
    required this.child,
  });
  final bool active;
  final bool firstEntrance;
  final double direction;
  final VoidCallback onExited;
  final Widget child;

  @override
  State<_DestinationSurface> createState() => _DestinationSurfaceState();
}

class _DestinationSurfaceState extends State<_DestinationSurface> {
  final _scroll = ScrollController();
  late double _direction = widget.direction;
  Animation<double>? _position;

  @override
  void didUpdateWidget(_DestinationSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A fully arrived page can leave towards the previous destination. Keep
    // the existing trajectory when another tap interrupts it partway through.
    if (!widget.active && oldWidget.active && (_position?.value ?? 1) >= 1) {
      _direction = -widget.direction;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SpringMotion(
    initialValue: widget.firstEntrance ? 1 : 0,
    target: widget.active ? 1 : 0,
    spring: AppMemoryPolicy.constrained.value
        ? AppMotion.fastSpatialSpring
        : AppMotion.spatialSpring,
    onSettled: widget.active ? null : widget.onExited,
    builder: (position, child) {
      _position = position;
      final opacity = Animation<double>.fromValueListenable(
        position,
        transformer: (value) => value.clamp(0.0, 1.0),
      );
      return FadeTransition(
        // Under pressure the previous page is already unmounted. Translate
        // the incoming page directly without compositing a fullscreen fade.
        opacity: AppMemoryPolicy.constrained.value
            ? const AlwaysStoppedAnimation(1)
            : opacity,
        child: MotionTranslation(
          fractional: true,
          position: Tween<Offset>(
            begin: Offset(
              .035 *
                  _direction *
                  (Directionality.of(context) == TextDirection.rtl ? -1 : 1),
              0,
            ),
            end: Offset.zero,
          ).animate(position),
          child: FluidPage.share(
            widget.firstEntrance
                ? FluidPage.animationOf(context) ?? opacity
                : opacity,
            child,
          ),
        ),
      );
    },
    child: IgnorePointer(
      ignoring: !widget.active,
      child: ExcludeSemantics(
        excluding: !widget.active,
        child: ExcludeFocus(
          excluding: !widget.active,
          child: TickerMode(
            enabled: widget.active,
            child: HeroMode(
              enabled: widget.active,
              child: PrimaryScrollController(
                controller: _scroll,
                child: RepaintBoundary(child: widget.child),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
