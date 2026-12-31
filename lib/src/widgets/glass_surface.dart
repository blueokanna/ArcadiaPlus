import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';

import '../providers/navigation_preferences.dart';
import '../utils/app_memory_policy.dart';
import '../utils/app_render_policy.dart';

/// Only the background of the capsule is filtered. Icons, text, ink and hit
/// targets stay in a separate layer, even as the effect changes at runtime.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.borderRadius,
    required this.appearance,
    required this.child,
    this.padding = EdgeInsets.zero,
  });

  final NavigationAppearance appearance;
  final BorderRadius borderRadius;
  final Widget child;
  final EdgeInsets padding;
  bool get _indicator => false;
  static final _renderBudget = Listenable.merge([
    AppMemoryPolicy.underPressure,
    AppMemoryPolicy.constrained,
    AppRenderPolicy.limited,
  ]);

  // Luminance-preserving saturation, applied only to the sampled backdrop.
  static const _aeroSaturation = ui.ColorFilter.matrix([
    1.315,
    -.286,
    -.029,
    0,
    0,
    -.085,
    1.114,
    -.029,
    0,
    0,
    -.085,
    -.286,
    1.371,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  ui.ImageFilter? _filter(NavigationEffect effect, {required bool limited}) {
    if (effect == NavigationEffect.solid) return null;
    // The selection samples the already filtered bar. Keep its local kernel
    // small so the combined blur stays close to the chosen radius.
    final sigma = limited
        ? (_indicator ? 0.0 : appearance.blur.clamp(0.0, 8.0))
        : _indicator
        ? appearance.blur * .5
        : appearance.blur;
    final blur = sigma > 0
        ? ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: ui.TileMode.clamp,
          )
        : null;
    if (effect != NavigationEffect.aeroGlass) return blur;
    return blur == null
        ? _aeroSaturation
        : ui.ImageFilter.compose(outer: _aeroSaturation, inner: blur);
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    final colors = Theme.of(context).colorScheme;
    final indicator = _indicator;
    final dark = colors.brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: _renderBudget,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(padding: padding, child: child),
      ),
      builder: (context, child) {
        final limited = AppRenderPolicy.limited.value;
        final effect =
            highContrast ||
                AppMemoryPolicy.underPressure.value ||
                AppMemoryPolicy.constrained.value
            ? NavigationEffect.solid
            : limited && appearance.effect == NavigationEffect.liquidGlass
            ? NavigationEffect.gaussian
            : appearance.effect;
        final solid = effect == NavigationEffect.solid;
        final filter = _filter(effect, limited: limited);
        final base = indicator
            ? Color.alphaBlend(
                colors.primary.withValues(alpha: highContrast ? 0 : .075),
                dark ? Colors.black : Colors.white,
              )
            : colors.surfaceContainer;
        final tint = appearance.tint;
        // The indicator already sits above a tinted capsule. Leave enough of
        // that backdrop visible for the rim refraction to survive both layers.
        final opacity = indicator
            ? .73 + .23 * tint
            : dark
            ? .78 + .19 * tint
            : .76 + .20 * tint;
        final rim = highContrast
            ? colors.onSurface
            : indicator
            ? colors.primary.withValues(alpha: .10)
            : dark
            ? Colors.white.withValues(alpha: .17)
            : colors.onSurface.withValues(alpha: .13);
        Widget pane = DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            color: solid ? base : base.withValues(alpha: opacity),
            border: Border.all(color: rim, width: highContrast ? 1.5 : .8),
          ),
          child: switch (effect) {
            NavigationEffect.liquidGlass => _LiquidFinish(indicator: indicator),
            NavigationEffect.aeroGlass => _AeroFinish(indicator: indicator),
            _ => const SizedBox.expand(),
          },
        );
        if (effect == NavigationEffect.liquidGlass &&
            ui.ImageFilter.isShaderFilterSupported) {
          pane = _Refraction(blur: filter, indicator: indicator, child: pane);
        } else if (filter != null) {
          pane = BackdropFilter(filter: filter, child: pane);
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: borderRadius,
            boxShadow: [
              if (!solid && !limited)
                BoxShadow(
                  color: colors.shadow.withValues(alpha: dark ? .33 : .14),
                  blurRadius: indicator ? 6 : 18,
                  spreadRadius: indicator ? -2 : -4,
                  offset: Offset(0, indicator ? 2 : 6),
                ),
            ],
          ),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: Stack(
              children: [
                Positioned.fill(child: IgnorePointer(child: pane)),
                child!,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The moving selection has its own clipped backdrop, below all button labels.
class LiquidIndicator extends GlassSurface {
  const LiquidIndicator({
    super.key,
    required super.appearance,
    super.borderRadius = const BorderRadius.all(Radius.circular(1000)),
  }) : super(child: const SizedBox.expand());

  @override
  bool get _indicator => true;
}

class _LiquidFinish extends StatelessWidget {
  const _LiquidFinish({required this.indicator});
  final bool indicator;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? .065 : .38),
            colors.primary.withValues(alpha: indicator ? .02 : .025),
            Colors.transparent,
            Colors.white.withValues(alpha: dark ? .06 : .26),
          ],
          stops: const [0, .35, .70, 1],
        ),
      ),
    );
  }
}

class _AeroFinish extends StatelessWidget {
  const _AeroFinish({required this.indicator});
  final bool indicator;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final hue = Color.lerp(scheme.primary, const Color(0xff3cb6fa), .52)!;
    final light = Colors.white.withValues(alpha: dark ? .065 : .36);
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            light,
            hue.withValues(alpha: .12),
            hue.withValues(alpha: dark ? .11 : (indicator ? .20 : .18)),
            hue.withValues(alpha: .06),
            light,
          ],
          stops: const [0, .43, .47, .91, 1],
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Colors.transparent,
              light,
              Colors.transparent,
              light,
              Colors.transparent,
            ],
            stops: const [.06, .18, .32, .78, .83],
          ),
        ),
      ),
    );
  }
}

class _Refraction extends StatefulWidget {
  const _Refraction({
    required this.blur,
    required this.indicator,
    required this.child,
  });
  final ui.ImageFilter? blur;
  final bool indicator;
  final Widget child;

  @override
  State<_Refraction> createState() => _RefractionState();
}

class _RefractionState extends State<_Refraction> {
  ui.FragmentShader? _shader;
  ui.ImageFilter? _lens;

  @override
  void initState() {
    super.initState();
    _loadLens();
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
    // Keep the stages separate. On Impeller GLES a composed runtime shader
    // can sample the original, unblurred texture. Changing sigma through zero
    // must also retain this state's shader instance.
    final lens = _lens;
    // Fall back to the local Gaussian pass until the shader actually loads.
    // An active indicator lens refracts the bar without blurring it twice.
    final blur = widget.indicator && lens != null ? null : widget.blur;
    final pane = lens == null
        ? widget.child
        : BackdropFilter(filter: lens, child: widget.child);
    return blur == null ? pane : BackdropFilter(filter: blur, child: pane);
  }
}
