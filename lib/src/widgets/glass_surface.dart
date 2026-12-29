import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';

import '../utils/app_memory_policy.dart';

/// A bounded translucent surface with live backdrop blur and a specular edge.
///
/// The filter is clipped to the surface before it is composited. This keeps
/// the expensive offscreen pass local to the capsule instead of affecting the
/// whole page behind it.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.borderRadius,
    required this.child,
    required this.tint,
    this.blur = 18,
    this.padding = EdgeInsets.zero,
  });

  final BorderRadius borderRadius;
  final Widget child;
  final Color tint;
  final double blur;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => blur <= 0
      ? _surface(context, true)
      : ValueListenableBuilder<bool>(
          valueListenable: AppMemoryPolicy.constrained,
          builder: (context, constrained, _) => _surface(context, constrained),
        );

  Widget _surface(BuildContext context, bool constrained) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final opaque =
        constrained || MediaQuery.highContrastOf(context) || blur <= 0;
    final edge = Colors.white.withValues(alpha: dark ? .25 : .78);
    final base = tint.withValues(alpha: dark ? .69 : .65);
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: opaque ? tint : null,
        gradient: opaque
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    Colors.white.withValues(alpha: dark ? .10 : .36),
                    base,
                  ),
                  Color.alphaBlend(
                    colors.primary.withValues(alpha: .035),
                    base,
                  ),
                  Color.alphaBlend(colors.surface.withValues(alpha: .14), base),
                ],
                stops: const [0, .42, 1],
              ),
        border: Border.all(
          color: opaque ? colors.outlineVariant : edge,
          width: .8,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          if (!opaque)
            BoxShadow(
              color: colors.shadow.withValues(alpha: dark ? .36 : .16),
              blurRadius: 15,
              spreadRadius: -4,
              offset: const Offset(0, 5),
            ),
        ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: opaque
            ? surface
            : BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: blur,
                  sigmaY: blur,
                  tileMode: ui.TileMode.clamp,
                ),
                child: surface,
              ),
      ),
    );
  }
}

/// Refracts only the selected cell. The surrounding bar owns the Gaussian pass.
class LiquidIndicator extends StatefulWidget {
  const LiquidIndicator({super.key, this.refract = true, this.solid = false});

  final bool refract;
  final bool solid;

  @override
  State<LiquidIndicator> createState() => _LiquidIndicatorState();
}

class _LiquidIndicatorState extends State<LiquidIndicator> {
  ui.FragmentShader? _shader;
  ui.ImageFilter? _lens;
  bool _requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _prepareLens();
  }

  @override
  void didUpdateWidget(LiquidIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refract != widget.refract ||
        oldWidget.solid != widget.solid) {
      _prepareLens();
    }
  }

  void _prepareLens() {
    if (widget.refract &&
        !widget.solid &&
        !_requested &&
        !MediaQuery.highContrastOf(context) &&
        ui.ImageFilter.isShaderFilterSupported) {
      _requested = true;
      _loadLens();
    }
  }

  Future<void> _loadLens() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'assets/liquid_lens.frag',
      );
      if (!mounted) return;
      final shader = _shader = program.fragmentShader();
      final lens = ui.ImageFilter.shader(shader);
      setState(() => _lens = lens);
    } catch (error) {
      _shader?.dispose();
      _shader = null;
      debugPrint('Glass refraction unavailable: $error');
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    final solid = contrast || widget.solid;
    final dark = colors.brightness == Brightness.dark;
    final lens = _lens;
    final fill = colors.secondaryContainer;
    final surface = DecoratedBox(
      decoration: ShapeDecoration(
        shape: StadiumBorder(
          side: BorderSide(
            color: contrast
                ? colors.onSecondaryContainer
                : Colors.white.withValues(alpha: dark ? .32 : .88),
          ),
        ),
        color: solid ? fill : null,
        gradient: solid
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(
                    fill,
                    Colors.white,
                    dark ? .14 : .4,
                  )!.withValues(alpha: .88),
                  fill.withValues(alpha: .58),
                  fill.withValues(alpha: .83),
                ],
                stops: const [0, .48, 1],
              ),
      ),
    );
    if (solid || !widget.refract || lens == null) return surface;
    return ValueListenableBuilder<bool>(
      valueListenable: AppMemoryPolicy.constrained,
      child: surface,
      builder: (context, constrained, child) => constrained
          ? child!
          : ClipRRect(
              borderRadius: BorderRadius.circular(1000),
              child: BackdropFilter(filter: lens, child: child!),
            ),
    );
  }
}
