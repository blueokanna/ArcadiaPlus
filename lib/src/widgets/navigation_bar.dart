import 'dart:math' as math;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';

import '../providers/navigation_preferences.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import '../utils/navigation.dart';
import 'glass_surface.dart';
import 'spring_motion.dart';
import 'motion_translation.dart';

import 'package:arcadiaplus/src/l10n/app_localizations.dart';

extension on AppDestination {
  String label(AppLocalizations? strings) => switch (this) {
    AppDestination.home => strings?.home ?? 'Home',
    AppDestination.proxies => strings?.proxies ?? 'Proxies',
    AppDestination.profiles => strings?.profiles ?? 'Profiles',
    AppDestination.connections => strings?.requests ?? 'Requests',
    AppDestination.settings => strings?.settings ?? 'Settings',
  };

  IconData get icon => switch (this) {
    AppDestination.home => Icons.home_rounded,
    AppDestination.proxies => Icons.language_rounded,
    AppDestination.profiles => Icons.description_rounded,
    AppDestination.connections => Icons.swap_vertical_circle_rounded,
    AppDestination.settings => Icons.settings_rounded,
  };
}

/// Labels, selection, keyboard navigation and routes share one source of truth.
class AppNavigationBar extends StatelessWidget {
  final ValueChanged<int>? onDestinationSelected;
  final bool? vertical;
  const AppNavigationBar({
    super.key,
    this.onDestinationSelected,
    this.vertical,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => PlatformUtils.isOHOS,
    };
    final path = GoRouterState.of(context).uri.path;
    final selected = AppDestination.forPath(path) ?? AppDestination.settings;
    void navigate(int index) {
      final destination = AppDestination.values[index];
      if (destination.path == path) return;
      AnimationUtils.selectionHaptic();
      onDestinationSelected?.call(index);
      context.go(destination.path);
    }

    final appearance = context
        .select<NavigationPreferences?, NavigationAppearance>(
          (preferences) => preferences?.value ?? const NavigationAppearance(),
        );
    final side =
        vertical ??
        (!appearance.bottomOnWide &&
            PlatformUtils.shouldUseSideNavigation(context));
    final expanded = MediaQuery.sizeOf(context).width >= 1000;
    final material = appearance.effect == NavigationEffect.material;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final extent = side && expanded
        ? 56.0 + (scale - 1).clamp(0, 2) * 24
        : (side
                  ? 66.0
                  : material
                  ? 62.0
                  : 60.0) +
              (scale - 1).clamp(0, 2) * 28;
    Widget strip({bool draggable = true}) => _DestinationStrip(
      selected: selected.index,
      vertical: side,
      expanded: side && expanded,
      extent: extent,
      onSelected: navigate,
      draggable: draggable,
      appearance: appearance,
    );
    if (side) {
      return SizedBox(
        width: expanded ? 224 : 88,
        child: SafeArea(
          right: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  expanded ? 12 : 6,
                  20,
                  expanded ? 12 : 6,
                  20,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 28),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.asset(
                              dark
                                  ? 'assets/AcadiaPlusDark.jpg'
                                  : 'assets/AcadiaPlusLight.jpg',
                              width: 40,
                              height: 40,
                              fit: BoxFit.cover,
                              cacheWidth:
                                  (40 * MediaQuery.devicePixelRatioOf(context))
                                      .ceil(),
                              excludeFromSemantics: expanded,
                              semanticLabel: expanded ? null : 'ArcadiaPlus',
                            ),
                          ),
                          if (expanded) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'ArcadiaPlus',
                                maxLines: 2,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _NavigationSurface(
                      rail: true,
                      borderRadius: BorderRadius.circular(28),
                      appearance: appearance,
                      padding: const EdgeInsets.all(4),
                      child: strip(
                        draggable:
                            constraints.maxHeight >=
                            116 + extent * AppDestination.values.length,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    // Reserve the gap in Scaffold's measured bottom bar height so the last
    // scrollable item and floating actions always clear the capsule.
    final available =
        MediaQuery.sizeOf(context).height -
        MediaQuery.viewPaddingOf(context).vertical -
        extent -
        20;
    final lift = math.min(appearance.lift, math.max(0.0, available * .4));
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Padding(
        padding: EdgeInsets.only(bottom: lift),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: mobile ? 456 : 520),
            child: _NavigationSurface(
              key: const ValueKey('floating-navigation'),
              borderRadius: BorderRadius.circular(extent / 2 + 4),
              appearance: appearance,
              padding: EdgeInsets.symmetric(
                horizontal: material ? 8 : 4,
                vertical: 4,
              ),
              child: strip(),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavigationSurface extends StatelessWidget {
  const _NavigationSurface({
    super.key,
    this.rail = false,
    required this.borderRadius,
    required this.appearance,
    required this.padding,
    required this.child,
  });

  final bool rail;
  final BorderRadius borderRadius;
  final NavigationAppearance appearance;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (appearance.effect != NavigationEffect.material) {
      return GlassSurface(
        borderRadius: borderRadius,
        appearance: appearance,
        padding: padding,
        child: child,
      );
    }
    final content = Padding(padding: padding, child: child);
    if (rail) return content;
    final colors = Theme.of(context).colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    return Material(
      color: colors.brightness == Brightness.dark
          ? colors.surfaceContainerHigh
          : colors.surfaceContainerLowest,
      surfaceTintColor: Colors.transparent,
      elevation: contrast ? 0 : 3,
      shadowColor: colors.shadow.withValues(alpha: .38),
      shape: contrast
          ? StadiumBorder(side: BorderSide(color: colors.onSurface, width: 1.5))
          : AppShapes.pill,
      child: content,
    );
  }
}

/// The indicator follows a continuous position. Button contents update when it
/// crosses into another cell, and the router commits after release.
class _DestinationStrip extends StatefulWidget {
  const _DestinationStrip({
    this.preview = false,
    required this.selected,
    required this.vertical,
    required this.expanded,
    required this.extent,
    required this.onSelected,
    required this.draggable,
    required this.appearance,
  });
  final bool preview;
  final int selected;
  final bool vertical;
  final bool expanded;
  final double extent;
  final ValueChanged<int> onSelected;
  final bool draggable;
  final NavigationAppearance appearance;

  @override
  State<_DestinationStrip> createState() => _DestinationStripState();
}

class _DestinationStripState extends State<_DestinationStrip> {
  bool get _material => widget.appearance.effect == NavigationEffect.material;
  late final ValueNotifier<double> _dragPosition = ValueNotifier<double>(
    widget.selected.toDouble(),
  );
  final _preview = ValueNotifier<int?>(null);
  Animation<double>? _motion;
  bool _dragging = false;
  double _origin = 0;
  double _grabOffset = 0;

  @override
  void didUpdateWidget(_DestinationStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      _origin = _motion?.value ?? oldWidget.selected.toDouble();
    }
    if (widget.selected != oldWidget.selected ||
        widget.vertical != oldWidget.vertical ||
        !widget.draggable) {
      _dragging = false;
      _preview.value = null;
    }
  }

  @override
  void dispose() {
    _dragPosition.dispose();
    _preview.dispose();
    super.dispose();
  }

  void _startDrag(double finger) {
    final current = (_motion?.value ?? widget.selected.toDouble()).clamp(
      0.0,
      AppDestination.values.length - 1.0,
    );
    final grab = current - finger;
    _grabOffset = grab.abs() <= .5 ? grab : 0;
    setState(() => _dragging = true);
    _updateDrag(finger);
  }

  void _updateDrag(double finger) {
    if (!_dragging) return;
    final position = (finger + _grabOffset).clamp(
      0.0,
      AppDestination.values.length - 1.0,
    );
    _dragPosition.value = position;
    final index = position.round();
    if (_preview.value != index &&
        (_preview.value ?? widget.selected) != index) {
      AnimationUtils.scrollHaptic();
    }
    _preview.value = index;
  }

  void _finishDrag({bool cancelled = false}) {
    if (!_dragging) return;
    setState(() {
      _dragging = false;
      _origin = _dragPosition.value;
    });
    _preview.value = null;
    final target = _dragPosition.value.round();
    if (!cancelled) widget.onSelected(target);
  }

  @override
  Widget build(BuildContext context) {
    final buttons = [
      for (final destination in AppDestination.values)
        _button(context, destination),
    ];
    void step(int delta) =>
        widget.onSelected((widget.selected + delta) % buttons.length);
    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          widget.vertical
              ? LogicalKeyboardKey.arrowDown
              : LogicalKeyboardKey.arrowRight,
        ): () => step(
          Directionality.of(context) == TextDirection.rtl && !widget.vertical
              ? -1
              : 1,
        ),
        SingleActivator(
          widget.vertical
              ? LogicalKeyboardKey.arrowUp
              : LogicalKeyboardKey.arrowLeft,
        ): () => step(
          Directionality.of(context) == TextDirection.rtl && !widget.vertical
              ? 1
              : -1,
        ),
        const SingleActivator(LogicalKeyboardKey.home): () =>
            widget.onSelected(0),
        const SingleActivator(LogicalKeyboardKey.end): () =>
            widget.onSelected(buttons.length - 1),
      },
      child: SizedBox(
        height: widget.vertical
            ? widget.extent * buttons.length
            : widget.extent,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cellWidth = widget.vertical
                ? constraints.maxWidth
                : constraints.maxWidth / buttons.length;
            final reverse =
                !widget.vertical &&
                Directionality.of(context) == TextDirection.rtl;
            final strip = RepaintBoundary(
              child: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    width: cellWidth,
                    height: widget.extent,
                    child: _indicator(context, buttons.length, reverse),
                  ),
                  if (widget.vertical)
                    Column(children: buttons)
                  else
                    Row(
                      children: [
                        for (final button in buttons) Expanded(child: button),
                      ],
                    ),
                ],
              ),
            );
            if (!widget.draggable || cellWidth <= 0) return strip;
            double finger(Offset localPosition) {
              final cell = widget.vertical
                  ? localPosition.dy / widget.extent - .5
                  : localPosition.dx / cellWidth - .5;
              return reverse ? buttons.length - 1 - cell : cell;
            }

            void start(DragStartDetails details) =>
                _startDrag(finger(details.localPosition));
            void update(DragUpdateDetails details) =>
                _updateDrag(finger(details.localPosition));
            void end(DragEndDetails details) => _finishDrag();
            void cancel() => _finishDrag(cancelled: true);
            // Flutter may report onEnd for an accepted drag with a cancelled pointer.
            return Listener(
              onPointerCancel: (_) => _finishDrag(cancelled: true),
              child: GestureDetector(
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: widget.vertical ? null : start,
                onHorizontalDragUpdate: widget.vertical ? null : update,
                onHorizontalDragEnd: widget.vertical ? null : end,
                onHorizontalDragCancel: widget.vertical ? null : cancel,
                onVerticalDragStart: widget.vertical ? start : null,
                onVerticalDragUpdate: widget.vertical ? update : null,
                onVerticalDragEnd: widget.vertical ? end : null,
                onVerticalDragCancel: widget.vertical ? cancel : null,
                child: strip,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _indicator(BuildContext context, int count, bool reverse) {
    final colors = Theme.of(context).colorScheme;
    final child = _material
        ? Align(
            alignment: widget.expanded ? Alignment.center : Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: widget.expanded ? 0 : 6),
              child: SizedBox(
                width: widget.expanded ? double.infinity : 56,
                height: widget.expanded ? widget.extent - 8 : 32,
                child: DecoratedBox(
                  key: const ValueKey('navigation-indicator'),
                  decoration: ShapeDecoration(
                    color: colors.brightness == Brightness.dark
                        ? colors.tertiaryContainer
                        : colors.tertiaryFixed,
                    shape: AppShapes.pill,
                  ),
                ),
              ),
            ),
          )
        : Padding(
            padding: widget.expanded
                ? const EdgeInsets.symmetric(vertical: 4)
                : EdgeInsets.zero,
            child: LiquidIndicator(
              key: const ValueKey('navigation-indicator'),
              appearance: widget.appearance,
              borderRadius: BorderRadius.circular(widget.expanded ? 18 : 1000),
            ),
          );
    Offset translation(double position) {
      final value = position.clamp(0.0, count - 1.0);
      if (widget.vertical) return Offset(0, value);
      return Offset(reverse ? count - 1 - value : value, 0);
    }

    final elasticity = AppMotion.enabled(context)
        ? widget.appearance.elasticity
        : 0.0;
    Widget track(Animation<double> motion, Widget indicator) {
      _motion = motion;
      if (_material || elasticity == 0) {
        return MotionTranslation(
          fractional: true,
          position: motion.drive(Animatable<Offset>.fromCallback(translation)),
          child: indicator,
        );
      }
      return MotionTranslation(
        fractional: true,
        position: motion.drive(Animatable<Offset>.fromCallback(translation)),
        child: SpringMotion(
          target: _dragging && elasticity > 0 ? 1 : 0,
          spring: AppMotion.fastSpatialSpring,
          builder: (grip, child) => AnimatedBuilder(
            animation: Listenable.merge([grip, motion]),
            child: child,
            builder: (context, child) {
              final position = motion.value.clamp(0.0, count - 1.0);
              final travel = (widget.selected - _origin).abs();
              final remaining = (widget.selected - position).abs();
              final fraction = travel < .001
                  ? 0.0
                  : (remaining / travel).clamp(0.0, 1.0);
              // The leading and trailing edges meet at rest. Limit extension
              // at the ends so an overshooting spring cannot clip the lens.
              final flight = _dragging
                  ? 0.0
                  : 4 * fraction * (1 - fraction) * math.min(1.0, travel);
              final edge = math.min(position, count - 1 - position);
              final stretch = math.min(
                .045 + 2 * edge,
                elasticity * (.21 * grip.value + .38 * flight),
              );
              final cross = 1 - .24 * stretch;
              return Transform.scale(
                scaleX: widget.vertical ? cross : 1 + stretch,
                scaleY: widget.vertical ? 1 + stretch : cross,
                child: child,
              );
            },
          ),
          child: indicator,
        ),
      );
    }

    return SpringMotion(
      target: widget.selected.toDouble(),
      tracking: _dragging ? _dragPosition : null,
      builder: track,
      child: child,
    );
  }

  Widget _button(BuildContext context, AppDestination item) {
    final index = item.index;
    final path = widget.preview ? 'preview-${item.name}' : item.path;
    final title = item.label(AppLocalizations.of(context));
    final isSelected = index == widget.selected;
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: title,
      excludeFromSemantics: true,
      child: SizedBox(
        height: widget.extent,
        width: double.infinity,
        child: TextButton(
          key: ValueKey('nav-$path'),
          onPressed: () => widget.onSelected(index),
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(
              horizontal: widget.expanded ? 16 : 2,
              vertical: 4,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(widget.expanded ? 18 : 30),
            ),
            minimumSize: const Size(48, 48),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          // TextButton creates its own semantics boundary. Keep the active
          // state on the same accessible node as the label and tap action.
          child: Semantics(
            selected: isSelected,
            child: ValueListenableBuilder<int?>(
              valueListenable: _preview,
              builder: (context, preview, _) {
                final lit = index == (preview ?? widget.selected);
                final color = _material
                    ? (lit
                          ? colors.brightness == Brightness.dark
                                ? colors.onTertiaryContainer
                                : colors.onTertiaryFixed
                          : colors.onSurfaceVariant)
                    : lit
                    ? Color.lerp(
                        widget.vertical ? colors.primary : colors.tertiary,
                        colors.brightness == Brightness.dark
                            ? Colors.white
                            : Colors.black,
                        colors.brightness == Brightness.dark ? .20 : .33,
                      )!
                    : Color.lerp(
                        colors.onSurface,
                        colors.onSurfaceVariant,
                        .25,
                      )!;
                final textTheme = Theme.of(context).textTheme;
                final label = Text(
                  title,
                  maxLines: widget.expanded ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: widget.expanded
                      ? TextAlign.start
                      : TextAlign.center,
                  style:
                      (widget.expanded
                              ? textTheme.labelLarge
                              : textTheme.labelSmall)
                          ?.copyWith(
                            color: _material && !widget.expanded && lit
                                ? colors.onSurface
                                : color,
                            fontSize: widget.expanded ? null : 12,
                            height: 1.2,
                            letterSpacing: 0,
                            fontWeight: lit ? FontWeight.w700 : FontWeight.w500,
                          ),
                );
                final glyph = Icon(
                  item.icon,
                  key: ValueKey('glyph-$path-$lit'),
                  size: _material
                      ? 24
                      : widget.expanded
                      ? 22
                      : 26,
                  color: color,
                );
                final icon = _material
                    ? glyph
                    : SpringMotion(
                        target: lit ? widget.appearance.elasticity : 0,
                        spring: AppMotion.fastSpatialSpring,
                        builder: (emphasis, child) => MotionTranslation(
                          position: emphasis.drive(
                            Tween(
                              begin: Offset.zero,
                              end: widget.expanded
                                  ? Offset.zero
                                  : const Offset(0, -1),
                            ),
                          ),
                          child: ScaleTransition(
                            scale: emphasis.drive(Tween(begin: 1.0, end: 1.07)),
                            child: child,
                          ),
                        ),
                        child: glyph,
                      );
                return widget.expanded
                    ? Row(
                        children: [
                          icon,
                          const SizedBox(width: 14),
                          Expanded(child: label),
                        ],
                      )
                    : _material
                    ? Column(
                        children: [
                          const SizedBox(height: 2),
                          SizedBox(height: 32, child: Center(child: icon)),
                          Expanded(child: Center(child: label)),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [icon, const SizedBox(height: 4), label],
                      );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// A local selection model lets the settings preview exercise the same drag,
/// keyboard and lens code without changing the application's route.
class NavigationPreview extends StatefulWidget {
  const NavigationPreview({super.key, required this.appearance});
  final NavigationAppearance appearance;

  @override
  State<NavigationPreview> createState() => _NavigationPreviewState();
}

class _NavigationPreviewState extends State<NavigationPreview> {
  int _selected = AppDestination.proxies.index;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final material = widget.appearance.effect == NavigationEffect.material;
    final extent = (material ? 62.0 : 66.0) + (scale - 1).clamp(0, 2) * 28;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        color: material ? colors.surfaceContainer : null,
        gradient: material
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  colors.primary,
                  colors.primaryContainer,
                  colors.tertiary,
                  colors.tertiaryContainer,
                ],
                stops: const [0, .42, .43, 1],
              ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 26),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: _NavigationSurface(
              borderRadius: BorderRadius.circular(extent / 2 + 6),
              appearance: widget.appearance,
              padding: material
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 4)
                  : const EdgeInsets.all(6),
              child: _DestinationStrip(
                preview: true,
                selected: _selected,
                vertical: false,
                expanded: false,
                extent: extent,
                draggable: true,
                appearance: widget.appearance,
                onSelected: (value) {
                  if (value == _selected) return;
                  AnimationUtils.selectionHaptic();
                  setState(() => _selected = value);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
