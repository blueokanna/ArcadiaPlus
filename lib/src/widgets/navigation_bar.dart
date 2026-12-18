import 'package:arcadia_expressive/material.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';

import '../theme/app_theme.dart';
import '../utils/navigation.dart';
import 'glass_surface.dart';
import 'spring_motion.dart';
import 'motion_translation.dart';
import 'material_press.dart';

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
  const AppNavigationBar({super.key, this.onDestinationSelected});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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

    final side = PlatformUtils.shouldUseSideNavigation(context);
    final expanded = MediaQuery.sizeOf(context).width >= 1000;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final extent = side && expanded
        ? 56.0 + (scale - 1).clamp(0, 2) * 24
        : 66.0 + (scale - 1).clamp(0, 2) * 28;
    final strip = _DestinationStrip(
      destinations: destinations,
      selected: index,
      vertical: side,
      expanded: side && expanded,
      extent: extent,
      onSelected: navigate,
    );
    if (side) {
      return SizedBox(
        width: expanded ? 224 : 88,
        child: SafeArea(
          right: false,
          child: GlassSurface(
            borderRadius: BorderRadius.circular(28),
            tint: colors.surface,
            blur: Theme.of(context).extension<WallpaperSurface>() == null
                ? 0
                : 12,
            child: SingleChildScrollView(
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
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.shield_rounded,
                            color: colors.onPrimaryContainer,
                            size: 23,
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
                  strip,
                ],
              ),
            ),
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Align(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: GlassSurface(
            key: const ValueKey('floating-navigation'),
            borderRadius: BorderRadius.circular(extent / 2 + 6),
            tint: colors.surfaceContainerLow,
            blur: 12,
            padding: const EdgeInsets.all(6),
            child: strip,
          ),
        ),
      ),
    );
  }
}

/// Only the indicator moves each frame. Destination buttons and routed content
/// remain outside the animation builder, including during an interrupted spring.
class _DestinationStrip extends StatefulWidget {
  const _DestinationStrip({
    required this.destinations,
    required this.selected,
    required this.vertical,
    required this.expanded,
    required this.extent,
    required this.onSelected,
  });
  final List<_Destination> destinations;
  final int selected;
  final bool vertical;
  final bool expanded;
  final double extent;
  final ValueChanged<int> onSelected;

  @override
  State<_DestinationStrip> createState() => _DestinationStripState();
}

class _DestinationStripState extends State<_DestinationStrip> {
  late final ValueNotifier<double> _dragPosition = ValueNotifier<double>(
    widget.selected.toDouble(),
  );
  // Keep the GPU lens alive when switching between the drag and spring trees.
  final _indicatorKey = GlobalKey();
  Animation<double>? _motion;
  double? _dragOrigin;
  double _startPosition = 0;

  @override
  void didUpdateWidget(_DestinationStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected ||
        widget.destinations.length != oldWidget.destinations.length ||
        widget.vertical != oldWidget.vertical) {
      _dragOrigin = null;
    }
  }

  @override
  void dispose() {
    _dragPosition.dispose();
    super.dispose();
  }

  void _startDrag(DragStartDetails details) {
    _startPosition = _motion?.value ?? widget.selected.toDouble();
    _dragPosition.value = _startPosition;
    setState(() => _dragOrigin = details.localPosition.dx);
  }

  void _updateDrag(DragUpdateDetails details, double cellWidth) {
    final origin = _dragOrigin;
    if (origin == null || cellWidth == 0) return;
    // Keep the unclamped displacement so overshooting an end then reversing
    // does not pull the lens away from the finger.
    final cells = (details.localPosition.dx - origin) / cellWidth;
    _dragPosition.value = (_startPosition + cells).clamp(
      0.0,
      widget.destinations.length - 1.0,
    );
  }

  void _finishDrag({bool cancelled = false}) {
    if (_dragOrigin == null) return;
    setState(() => _dragOrigin = null);
    final target = _dragPosition.value.round();
    if (!cancelled && target != widget.selected) widget.onSelected(target);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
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
                    child: _indicator(context, colors, buttons.length, reverse),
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
            if (widget.vertical) return strip;
            // An accepted horizontal drag reports onEnd even on pointer
            // cancellation. Cancel first so that onEnd cannot commit a route.
            return Listener(
              onPointerCancel: (_) => _finishDrag(cancelled: true),
              child: GestureDetector(
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: _startDrag,
                onHorizontalDragUpdate: (details) =>
                    _updateDrag(details, reverse ? -cellWidth : cellWidth),
                onHorizontalDragEnd: (_) => _finishDrag(),
                onHorizontalDragCancel: () => _finishDrag(cancelled: true),
                child: strip,
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _indicator(
    BuildContext context,
    ColorScheme colors,
    int count,
    bool reverse,
  ) {
    final child = Padding(
      key: _indicatorKey,
      padding: widget.expanded
          ? const EdgeInsets.symmetric(vertical: 4)
          : const EdgeInsets.symmetric(horizontal: 2),
      child: widget.vertical
          ? DecoratedBox(
              key: const ValueKey('navigation-indicator'),
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(widget.expanded ? 18 : 30),
              ),
            )
          : const LiquidIndicator(key: ValueKey('navigation-indicator')),
    );
    Offset translation(double position) {
      final value = position.clamp(0.0, count - 1.0);
      if (widget.vertical) return Offset(0, value);
      return Offset(reverse ? count - 1 - value : value, 0);
    }

    Widget track(Animation<double> motion, Widget indicator) {
      _motion = motion;
      return MotionTranslation(
        fractional: true,
        position: motion.drive(Animatable<Offset>.fromCallback(translation)),
        child: indicator,
      );
    }

    if (_dragOrigin != null) {
      return track(Animation<double>.fromValueListenable(_dragPosition), child);
    }
    return SpringMotion(
      initialValue: _dragPosition.value,
      target: widget.selected.toDouble(),
      builder: track,
      child: child,
    );
  }

  Widget _button(BuildContext context, int index) {
    final item = widget.destinations[index];
    final isSelected = index == widget.selected;
    final colors = Theme.of(context).colorScheme;
    final label = Text(
      item.label,
      maxLines: widget.expanded ? 2 : 1,
      overflow: TextOverflow.ellipsis,
      textAlign: widget.expanded ? TextAlign.start : TextAlign.center,
    );
    final icon = Icon(
      isSelected ? item.selected : item.icon,
      size: widget.expanded ? 22 : 24,
    );
    return Semantics(
      selected: isSelected,
      child: Tooltip(
        message: item.label,
        excludeFromSemantics: true,
        child: SizedBox(
          height: widget.extent,
          width: double.infinity,
          child: MaterialPress(
            enabled: true,
            builder: (states, _) => TextButton(
              statesController: states,
              key: ValueKey('nav-${item.path}'),
              onPressed: () => widget.onSelected(index),
              style: TextButton.styleFrom(
                foregroundColor: isSelected
                    ? colors.onSecondaryContainer
                    : colors.onSurfaceVariant,
                textStyle:
                    (widget.expanded
                            ? Theme.of(context).textTheme.labelLarge
                            : Theme.of(context).textTheme.labelSmall)
                        ?.copyWith(
                          fontWeight: isSelected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                padding: EdgeInsets.symmetric(
                  horizontal: widget.expanded ? 16 : 2,
                  vertical: 4,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(
                    widget.expanded ? 18 : 30,
                  ),
                ),
                minimumSize: const Size(48, 48),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: widget.expanded
                  ? Row(
                      children: [
                        icon,
                        const SizedBox(width: 14),
                        Expanded(child: label),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [icon, const SizedBox(height: 4), label],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
