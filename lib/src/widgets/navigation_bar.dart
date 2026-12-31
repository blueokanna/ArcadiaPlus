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
import '../utils/navigation.dart';
import 'glass_surface.dart';
import 'spring_motion.dart';
import 'motion_translation.dart';

import 'package:arcadiaplus/src/l10n/app_localizations.dart';

typedef _Destination = ({
  String path,
  String label,
  IconData icon,
  IconData selected,
});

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
    final l10n = AppLocalizations.of(context);
    final mobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => PlatformUtils.isOHOS,
    };
    final destinations = <_Destination>[
      (
        path: AppDestination.home.path,
        label: l10n?.home ?? 'Home',
        icon: Icons.space_dashboard_outlined,
        selected: Icons.space_dashboard_rounded,
      ),
      (
        path: AppDestination.proxies.path,
        label: l10n?.proxies ?? 'Proxies',
        icon: Icons.public_outlined,
        selected: Icons.public_rounded,
      ),
      (
        path: AppDestination.profiles.path,
        label: l10n?.profiles ?? 'Profiles',
        icon: Icons.folder_outlined,
        selected: Icons.folder_rounded,
      ),
      (
        path: AppDestination.connections.path,
        label: l10n?.connectionsShort ?? 'Conns',
        icon: Icons.hub_outlined,
        selected: Icons.hub_rounded,
      ),
      if (!mobile)
        (
          path: AppDestination.logs.path,
          label: l10n?.logs ?? 'Logs',
          icon: Icons.article_outlined,
          selected: Icons.article_rounded,
        ),
      (
        path: AppDestination.settings.path,
        label: l10n?.settings ?? 'Settings',
        icon: Icons.tune_outlined,
        selected: Icons.tune_rounded,
      ),
    ];
    final path = GoRouterState.of(context).uri.path;
    final match = destinations.indexWhere((item) => item.path == path);
    final index = match < 0 ? destinations.length - 1 : match;
    void navigate(int index) {
      if (destinations[index].path == path) return;
      AnimationUtils.selectionHaptic();
      onDestinationSelected?.call(index);
      context.go(destinations[index].path);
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
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final extent = side && expanded
        ? 56.0 + (scale - 1).clamp(0, 2) * 24
        : (side ? 66.0 : 56.0) + (scale - 1).clamp(0, 2) * 28;
    Widget strip({bool draggable = true}) => _DestinationStrip(
      destinations: destinations,
      selected: index,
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
                    GlassSurface(
                      borderRadius: BorderRadius.circular(28),
                      appearance: appearance,
                      padding: const EdgeInsets.all(4),
                      child: strip(
                        draggable:
                            constraints.maxHeight >=
                            116 + extent * destinations.length,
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
      minimum: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Padding(
        padding: EdgeInsets.only(bottom: lift),
        child: Align(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: GlassSurface(
              key: const ValueKey('floating-navigation'),
              borderRadius: BorderRadius.circular(extent / 2 + 4),
              appearance: appearance,
              padding: const EdgeInsets.all(4),
              child: strip(),
            ),
          ),
        ),
      ),
    );
  }
}

/// The indicator follows a continuous position. Button contents update when it
/// crosses into another cell, and the router commits after release.
class _DestinationStrip extends StatefulWidget {
  const _DestinationStrip({
    required this.destinations,
    required this.selected,
    required this.vertical,
    required this.expanded,
    required this.extent,
    required this.onSelected,
    required this.draggable,
    required this.appearance,
  });
  final List<_Destination> destinations;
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
        widget.destinations.length != oldWidget.destinations.length ||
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
      widget.destinations.length - 1.0,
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
      widget.destinations.length - 1.0,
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
      for (var i = 0; i < widget.destinations.length; i++) _button(context, i),
    ];
    void step(int delta) => widget.onSelected(
      (widget.selected + delta) % widget.destinations.length,
    );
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
            widget.onSelected(widget.destinations.length - 1),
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
    final child = Padding(
      padding: widget.expanded
          ? const EdgeInsets.symmetric(vertical: 4)
          : const EdgeInsets.symmetric(horizontal: 2),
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

  Widget _button(BuildContext context, int index) {
    final item = widget.destinations[index];
    final isSelected = index == widget.selected;
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: isSelected,
      child: Tooltip(
        message: item.label,
        excludeFromSemantics: true,
        child: SizedBox(
          height: widget.extent,
          width: double.infinity,
          child: TextButton(
            key: ValueKey('nav-${item.path}'),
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
            child: ValueListenableBuilder<int?>(
              valueListenable: _preview,
              builder: (context, preview, _) {
                final lit = index == (preview ?? widget.selected);
                final color = lit
                    ? _selectedInk(colors, widget.appearance.tint)
                    : colors.onSurface;
                final textTheme = Theme.of(context).textTheme;
                final label = Text(
                  item.label,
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
                            color: color,
                            fontWeight: lit ? FontWeight.w700 : FontWeight.w500,
                          ),
                );
                final icon = SpringMotion(
                  target: lit ? widget.appearance.elasticity : 0,
                  spring: AppMotion.fastSpatialSpring,
                  builder: (emphasis, child) => MotionTranslation(
                    position: emphasis.drive(
                      Tween(
                        begin: Offset.zero,
                        end: widget.expanded
                            ? Offset.zero
                            : const Offset(0, -2),
                      ),
                    ),
                    child: ScaleTransition(
                      scale: emphasis.drive(Tween(begin: 1.0, end: 1.13)),
                      child: child,
                    ),
                  ),
                  child: Icon(
                    lit ? item.selected : item.icon,
                    color: color,
                    size: widget.expanded ? 22 : 24,
                  ),
                );
                return widget.expanded
                    ? Row(
                        children: [
                          icon,
                          const SizedBox(width: 14),
                          Expanded(child: label),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [icon, const SizedBox(height: 2), label],
                      );
              },
            ),
          ),
        ),
      ),
    );
  }

  // At low tint the moving selection can overlap both light and dark content.
  // Keep the theme hue while increasing contrast as the glass clears.
  static Color _selectedInk(ColorScheme colors, double tint) {
    final dark = colors.brightness == Brightness.dark;
    return Color.lerp(
      colors.onSecondaryContainer,
      dark ? Colors.white : Colors.black,
      (dark ? .6 : .55) - .28 * tint,
    )!;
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
  int _selected = 1;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final extent = 66.0 + (scale - 1).clamp(0, 2) * 28;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 26),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: GlassSurface(
              borderRadius: BorderRadius.circular(extent / 2 + 6),
              appearance: widget.appearance,
              padding: const EdgeInsets.all(6),
              child: _DestinationStrip(
                destinations: [
                  (
                    path: 'preview-home',
                    label: l10n?.home ?? 'Home',
                    icon: Icons.space_dashboard_outlined,
                    selected: Icons.space_dashboard_rounded,
                  ),
                  (
                    path: 'preview-proxies',
                    label: l10n?.proxies ?? 'Proxies',
                    icon: Icons.public_outlined,
                    selected: Icons.public_rounded,
                  ),
                  (
                    path: 'preview-settings',
                    label: l10n?.settings ?? 'Settings',
                    icon: Icons.tune_outlined,
                    selected: Icons.tune_rounded,
                  ),
                ],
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
