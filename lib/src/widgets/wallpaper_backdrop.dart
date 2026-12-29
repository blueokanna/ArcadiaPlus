import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../providers/wallpaper_provider.dart';
import '../services/storage_service.dart';
import '../services/wallpaper_image.dart';
import '../theme/app_motion.dart';
import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';
import 'expressive_shape.dart';

class WallpaperBackdrop extends StatelessWidget {
  const WallpaperBackdrop({super.key, required this.child});

  final Widget child;
  static final _contrastFloors = Expando<double>('wallpaper contrast');

  @override
  Widget build(BuildContext context) {
    final settings = context.select(
      (WallpaperProvider value) => value.settings,
    );
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<bool>(
      valueListenable: AppLifecycle.instance.visible,
      child: child,
      builder: (context, visible, child) => ColoredBox(
        color: scheme.surface,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (visible)
              IgnorePointer(
                child: settings.isVisible
                    ? RepaintBoundary(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            picture(settings),
                            ColoredBox(color: scrim(scheme, settings.dim)),
                          ],
                        ),
                      )
                    : const _PetalBackdrop(),
              ),
            child!,
          ],
        ),
      ),
    );
  }

  static Color scrim(ColorScheme scheme, double dim) {
    final floor = _contrastFloors[scheme] ??= _contrastFloor(scheme);
    return scheme.surface.withValues(alpha: floor + (1 - floor) * dim);
  }

  static double _contrastFloor(ColorScheme scheme) {
    final extreme = scheme.brightness == Brightness.light
        ? Colors.black
        : Colors.white;
    final foregrounds = [
      scheme.onSurface,
      scheme.onSurfaceVariant,
      scheme.primary,
      scheme.secondary,
      scheme.tertiary,
      scheme.error,
    ].map((color) => color.computeLuminance()).toList(growable: false);
    // Mixing towards the surface bounds the luminance of every wallpaper
    // pixel. Evaluate that bound for the ordinary foreground roles.
    for (var percent = 60; percent < 100; percent++) {
      final alpha = percent / 100;
      final lightness = Color.alphaBlend(
        scheme.surface.withValues(alpha: alpha),
        extreme,
      ).computeLuminance();
      if (foregrounds.every(
        (luminance) =>
            (math.max(luminance, lightness) + .05) /
                (math.min(luminance, lightness) + .05) >=
            4.5,
      )) {
        return alpha;
      }
    }
    return 1;
  }

  /// The preview and the full backdrop use the same framing and cache key.
  static Widget picture(
    WallpaperSettings wallpaper, {
    Color errorColor = Colors.transparent,
  }) {
    final alignment = Alignment(wallpaper.alignmentX, wallpaper.alignmentY);
    Widget picture = ValueListenableBuilder<bool>(
      valueListenable: AppMemoryPolicy.constrained,
      builder: (context, constrained, _) => Image(
        key: ValueKey(wallpaper.imagePath),
        image: imageProvider(
          wallpaper.imagePath!,
          blur: wallpaper.blur,
          constrained: constrained,
        ),
        fit: BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.low,
        gaplessPlayback: !constrained,
        excludeFromSemantics: true,
        errorBuilder: (context, error, stackTrace) =>
            ColoredBox(color: errorColor),
      ),
    );

    if (wallpaper.zoom > WallpaperSettings.minZoom) {
      picture = ClipRect(
        child: Transform.scale(
          scale: wallpaper.zoom,
          alignment: alignment,
          child: picture,
        ),
      );
    }

    if (wallpaper.blur > 0) {
      picture = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: wallpaper.blur,
          sigmaY: wallpaper.blur,
          tileMode: ui.TileMode.clamp,
        ),
        child: picture,
      );
    }
    return picture;
  }

  static WallpaperImage imageProvider(
    String path, {
    double blur = 0,
    bool constrained = false,
  }) => WallpaperImage(
    path,
    constrained
        ? WallpaperImage.smallExtent
        : blur >= 8
        ? WallpaperImage.blurredExtent
        : WallpaperImage.sharpExtent,
  );
}

class _PetalBackdrop extends StatefulWidget {
  const _PetalBackdrop();

  @override
  State<_PetalBackdrop> createState() => _PetalBackdropState();
}

class _PetalBackdropState extends State<_PetalBackdrop>
    with SingleTickerProviderStateMixin {
  AnimationController? _motion;
  Animation<double>? _progress;

  @override
  void initState() {
    super.initState();
    AppMemoryPolicy.constrained.addListener(_pressureChanged);
  }

  void _pressureChanged() => setState(() => _sync(AppMotion.enabled(context)));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync(AppMotion.enabled(context));
  }

  void _sync(bool enabled) {
    if (!enabled || AppMemoryPolicy.constrained.value) {
      _motion?.stop();
      return;
    }
    final motion = _motion ??= AnimationController(
      vsync: this,
      duration: const Duration(seconds: 7),
    );
    _progress ??= motion.drive(CurveTween(curve: Curves.easeInOutSine));
    if (!motion.isAnimating) motion.repeat(reverse: true);
  }

  @override
  void dispose() {
    AppMemoryPolicy.constrained.removeListener(_pressureChanged);
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = math.min(MediaQuery.sizeOf(context).shortestSide * .7, 320.0);
    return Align(
      alignment: const AlignmentDirectional(.58, -.16),
      child: ExpressiveShape(
        key: const ValueKey('wallpaper-petals'),
        progress: _progress ?? const AlwaysStoppedAnimation(0),
        pair: ExpressiveShapePair.petals,
        child: SizedBox.square(
          dimension: size,
          child: ColoredBox(color: scheme.primary.withValues(alpha: .10)),
        ),
      ),
    );
  }
}
