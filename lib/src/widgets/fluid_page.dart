import 'package:arcadia_expressive/material.dart';

import 'expressive_shape.dart';

import '../theme/app_motion.dart';
import 'page_insets.dart';
import 'motion_translation.dart';
import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';

/// One finite timeline per page, shared by entrance and shape transitions.
/// Rendering stays on Flutter's scheduler; no timer, polling or idle loop.
class FluidPage extends StatefulWidget {
  const FluidPage({super.key, required this.child, this.routeOnly = false});
  final Widget child;
  final bool routeOnly;

  static Animation<double>? animationOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FluidScope>()?.animation;

  static Animation<double>? sectionAnimationOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_FluidScope>();
    return scope?.routeOnly == true
        ? const AlwaysStoppedAnimation(1)
        : scope?.animation;
  }

  static Widget share(Animation<double> progress, Widget child) =>
      _FluidScope(animation: progress, child: child);
  @override
  State<FluidPage> createState() => _FluidPageState();
}

class _FluidPageState extends State<FluidPage>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curve;
  Animation<double>? _opacity;
  Animation<Offset>? _position;
  void _createEntrance() {
    if (_controller != null) return;
    final controller = _controller = AnimationController(
      vsync: this,
      duration: AppMotion.duration(context, AppMotion.pageEntrance),
      value: _started ? 1 : 0,
    );
    final curve = _curve = CurvedAnimation(
      parent: controller,
      curve: AppMotion.curve,
    );
    // A partially transparent page can require a screen-sized render target.
    // Keep the slide and section timeline on memory-constrained devices.
    _opacity = AppMemoryPolicy.constrained.value
        ? const AlwaysStoppedAnimation(1)
        : Tween<double>(begin: .65, end: 1).animate(curve);
    _position = Tween<Offset>(
      begin: const Offset(0, .012),
      end: Offset.zero,
    ).animate(curve);
  }

  bool _started = false;
  Animation<double>? _parentAnimation;
  Animation<double>? _routeAnimation;
  bool _timelineSelected = false;
  @override
  void initState() {
    super.initState();
    AppLifecycle.instance.visible.addListener(_pause);
  }

  void _pause() {
    if (!AppLifecycle.instance.isVisible) _controller?.value = 1;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _parentAnimation = FluidPage.animationOf(context);
    if (_parentAnimation != null) {
      _started = true;
      _controller?.value = 1;
      return;
    }
    if (!_timelineSelected) {
      _timelineSelected = true;
      final route = ModalRoute.of(context)?.animation;
      // The first route is already complete when mounted; give it one finite
      // entrance. Pushed routes keep the navigator's interactive timeline.
      if (route != null && route.status != AnimationStatus.completed) {
        // One eased shape timeline follows the navigator, including reversals
        // during back gestures. No second page controller or composited fade.
        _routeAnimation = route.drive(
          CurveTween(curve: AppMotion.standardCurve),
        );
      }
    }
    // A Material route already owns the page transition. Share its timeline
    // with shape reveals instead of stacking another fade/slide over it.
    if (_routeAnimation != null || widget.routeOnly) {
      _started = true;
      return;
    }
    _createEntrance();
    if (MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled ||
        !AppLifecycle.instance.isVisible) {
      _controller!.value = 1;
      _started = true;
    } else if (!_started) {
      _started = true;
      _controller!.forward();
    }
  }

  @override
  void dispose() {
    AppLifecycle.instance.visible.removeListener(_pause);
    _curve?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _FluidScope(
    routeOnly: widget.routeOnly,
    animation: MediaQuery.disableAnimationsOf(context)
        ? const AlwaysStoppedAnimation(1.0)
        : _parentAnimation ??
              _routeAnimation ??
              _curve ??
              const AlwaysStoppedAnimation(1),
    child:
        _parentAnimation != null || _routeAnimation != null || widget.routeOnly
        ? widget.child
        : FadeTransition(
            opacity: _opacity!,
            child: SlideTransition(position: _position!, child: widget.child),
          ),
  );
}

class _FluidScope extends InheritedWidget {
  const _FluidScope({
    required this.animation,
    this.routeOnly = false,
    required super.child,
  });
  final Animation<double> animation;
  final bool routeOnly;
  @override
  bool updateShouldNotify(_FluidScope oldWidget) =>
      oldWidget.animation != animation || oldWidget.routeOnly != routeOnly;
}

/// Spatial emphasis within a page or sheet, driven entirely by its parent.
/// The fixed travel distance also works for tall cards and large text.
class MotionSection extends StatelessWidget {
  const MotionSection({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final clock = FluidPage.sectionAnimationOf(context);
    if (clock == null || index >= 8 || !AppMotion.enabled(context)) {
      return MotionTranslation(
        position: const AlwaysStoppedAnimation(Offset.zero),
        child: child,
      );
    }
    final phase = clock.drive(
      CurveTween(
        curve: Interval(
          index.clamp(0, 7) * .04,
          1,
          curve: AppMotion.standardCurve,
        ),
      ),
    );
    return MotionTranslation(
      position: Tween<Offset>(
        begin: const Offset(0, 16),
        end: Offset.zero,
      ).animate(phase),
      child: child,
    );
  }
}

class FluidEmptyState extends StatelessWidget {
  const FluidEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final animation =
        context.dependOnInheritedWidgetOfExactType<_FluidScope>()?.animation ??
        const AlwaysStoppedAnimation(1.0);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        primary: false,
        padding: PageInsets.scroll(context, const EdgeInsets.all(24)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: (constraints.maxWidth - 48).clamp(0, double.infinity),
            minHeight:
                (constraints.maxHeight - 48 - PageInsets.bottomOf(context))
                    .clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ExpressiveShape(
                progress: animation,
                pair: ExpressiveShapePair.empty,
                child: ColoredBox(
                  color: colors.secondaryContainer,
                  child: SizedBox(
                    width: 88,
                    height: 88,
                    child: Icon(
                      icon,
                      size: 34,
                      color: colors.onSecondaryContainer,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                style: Theme.of(context).textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ),
              if (action case final action?) ...[
                const SizedBox(height: 24),
                action,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
