import 'dart:ui' show lerpDouble;

import 'package:arcadia_expressive/material.dart';

import '../theme/app_motion.dart';
import 'material_press.dart';
import 'spring_motion.dart';

/// Material 3 Expressive single selection with a shared frame clock. Each
/// segment keeps its own surface and focus while selection and press change.
class ExpressiveSegmentedControl<T> extends StatelessWidget {
  const ExpressiveSegmentedControl({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.pending = false,
    this.tonal = false,
  });

  final List<ButtonSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;
  final bool pending;
  final bool tonal;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 19;
      final hasFourIcons =
          segments.length == 4 && segments.any((s) => s.icon != null);
      final vertical =
          constraints.maxWidth <
              (segments.length == 2
                  ? 260
                  : hasFourIcons
                  ? MediaQuery.textScalerOf(context).scale(480)
                  : 360) ||
          largeText;
      final children = [
        for (final segment in segments)
          _Segment(
            key: ValueKey(segment.value),
            selected: segment.value == selected,
            pending: pending,
            tonal: tonal,
            onPressed: onChanged == null || !segment.enabled
                ? null
                : () {
                    if (segment.value != selected) onChanged!(segment.value);
                  },
            tooltip: segment.tooltip,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                ?segment.icon,
                if (segment.icon != null && segment.label != null)
                  const SizedBox(width: 8),
                if (segment.label case final label?) Flexible(child: label),
              ],
            ),
          ),
      ];
      // Keep four short options visible together on phone-width settings
      // cards. Give larger text and very narrow windows the full line.
      if (vertical &&
          !largeText &&
          children.length == 4 &&
          constraints.maxWidth >= 248) {
        return RepaintBoundary(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              for (final row in [children.take(2), children.skip(2)])
                Row(
                  spacing: 4,
                  children: [
                    for (final child in row)
                      Expanded(key: child.key, child: child),
                  ],
                ),
            ],
          ),
        );
      }
      return RepaintBoundary(
        child: Flex(
          direction: vertical ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: vertical
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.center,
          spacing: 4,
          children: [
            for (final child in children)
              if (vertical) child else Expanded(key: child.key, child: child),
          ],
        ),
      );
    },
  );
}

class _Segment extends StatelessWidget {
  const _Segment({
    super.key,
    required this.selected,
    required this.pending,
    required this.tonal,
    required this.onPressed,
    required this.tooltip,
    required this.child,
  });

  final bool selected;
  final bool pending;
  final bool tonal;
  final VoidCallback? onPressed;
  final String? tooltip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final motion = AppMotion.enabled(context);
    final selectedFill = tonal ? colors.secondaryContainer : colors.primary;
    final activeText = tonal ? colors.onSecondaryContainer : colors.onPrimary;
    final idleText = tonal
        ? colors.onSurfaceVariant
        : colors.onSecondaryContainer;
    final activeFill = enabled || pending
        ? selectedFill
        : Color.alphaBlend(colors.surface.withValues(alpha: .28), selectedFill);
    final idleFill = enabled || pending
        ? (tonal ? colors.surfaceContainer : colors.secondaryContainer)
        : colors.surfaceContainerHighest;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        inMutuallyExclusiveGroup: true,
        child: MaterialPress(
          enabled: enabled,
          scale: false,
          builder: (states, interaction) => SpringMotion(
            target: selected ? 1 : 0,
            spring: AppMotion.fastSpatialSpring,
            builder: (selection, child) => SpringMotion(
              target: motion && interaction.pressed ? 1 : 0,
              spring: AppMotion.pressSpring,
              builder: (press, child) => CustomPaint(
                painter: _SegmentSurface(
                  selection: selection,
                  press: press,
                  selectedColor: activeFill,
                  idleColor: idleFill,
                  foreground: selected ? activeText : idleText,
                  enabled: enabled,
                  focused: interaction.focused,
                  hovered: interaction.hovered,
                  staticPress: !motion && interaction.pressed,
                ),
                child: TextButton(
                  statesController: states,
                  onPressed: onPressed,
                  style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(48, 56)),
                    padding: WidgetStatePropertyAll(
                      EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    iconSize: WidgetStatePropertyAll(20),
                    animationDuration: Duration.zero,
                    backgroundColor: WidgetStatePropertyAll(Colors.transparent),
                    overlayColor: WidgetStatePropertyAll(Colors.transparent),
                    splashFactory: NoSplash.splashFactory,
                  ),
                  child: _SegmentLabel(
                    selection: selection,
                    activeFill: activeFill,
                    idleFill: idleFill,
                    activeText: activeText,
                    idleText: idleText,
                    child: child,
                  ),
                ),
              ),
              child: child,
            ),
            child: tooltip == null
                ? child
                : Tooltip(message: tooltip!, child: child),
          ),
        ),
      ),
    );
  }
}

class _SegmentLabel extends StatefulWidget {
  const _SegmentLabel({
    required this.selection,
    required this.activeFill,
    required this.idleFill,
    required this.activeText,
    required this.idleText,
    required this.child,
  });

  final Animation<double> selection;
  final Color activeFill, idleFill, activeText, idleText;
  final Widget child;

  @override
  State<_SegmentLabel> createState() => _SegmentLabelState();
}

class _SegmentLabelState extends State<_SegmentLabel> {
  late Color _color = _readableColor();

  Color _readableColor() {
    final progress = widget.selection.value.clamp(0.0, 1.0);
    final background =
        Color.lerp(
          widget.idleFill,
          widget.activeFill,
          progress,
        )!.computeLuminance() +
        .05;
    double contrast(Color color) {
      final value = color.computeLuminance() + .05;
      return value > background ? value / background : background / value;
    }

    final preferred = progress >= .5 ? widget.activeText : widget.idleText;
    final alternate = progress >= .5 ? widget.idleText : widget.activeText;
    if (contrast(preferred) >= 4.5) return preferred;
    if (contrast(alternate) >= 4.5) return alternate;
    return background >= .229 ? Colors.black : Colors.white;
  }

  void _update() {
    final color = _readableColor();
    if (_color != color) setState(() => _color = color);
  }

  @override
  void initState() {
    super.initState();
    widget.selection.addListener(_update);
  }

  @override
  void didUpdateWidget(_SegmentLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selection != oldWidget.selection) {
      oldWidget.selection.removeListener(_update);
      widget.selection.addListener(_update);
    }
    _color = _readableColor();
  }

  @override
  void dispose() {
    widget.selection.removeListener(_update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: TextStyle(color: _color),
    child: IconTheme.merge(
      data: IconThemeData(color: _color),
      child: widget.child,
    ),
  );
}

class _SegmentSurface extends CustomPainter {
  _SegmentSurface({
    required this.selection,
    required this.press,
    required this.selectedColor,
    required this.idleColor,
    required this.foreground,
    required this.enabled,
    required this.focused,
    required this.hovered,
    required this.staticPress,
  }) : super(repaint: Listenable.merge([selection, press]));

  final Animation<double> selection;
  final Animation<double> press;
  final Color selectedColor;
  final Color idleColor;
  final Color foreground;
  final bool enabled;
  final bool focused;
  final bool hovered;
  final bool staticPress;
  final Paint _paint = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    final selected = selection.value.clamp(0.0, 1.0);
    final pressed = press.value.clamp(0.0, 1.0);
    final height = size.height;
    final radius = lerpDouble(
      lerpDouble(16, height / 2, selected),
      12,
      pressed,
    )!;
    final shape = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    _paint.color = Color.lerp(idleColor, selectedColor, selected)!;
    canvas.drawRRect(shape, _paint);
    if (!enabled) return;
    final stateOpacity = staticPress
        ? .12
        : focused || hovered
        ? .08
        : 0.0;
    _paint.color = foreground.withValues(
      alpha: lerpDouble(stateOpacity, .12, pressed)!,
    );
    if (_paint.color.a > 0) canvas.drawRRect(shape, _paint);
    if (focused) {
      _paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = foreground;
      canvas.drawRRect(shape.deflate(2), _paint);
      _paint.style = PaintingStyle.fill;
    }
  }

  @override
  bool shouldRepaint(_SegmentSurface previous) =>
      selection != previous.selection ||
      press != previous.press ||
      selectedColor != previous.selectedColor ||
      idleColor != previous.idleColor ||
      foreground != previous.foreground ||
      enabled != previous.enabled ||
      focused != previous.focused ||
      hovered != previous.hovered ||
      staticPress != previous.staticPress;
}
