import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state_provider.dart';
import '../providers/wallpaper_provider.dart';
import '../services/storage_service.dart';
import '../services/wallpaper_image.dart';
import '../theme/app_motion.dart';
import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';
import '../utils/app_render_policy.dart';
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
    final serviceBusy = context.select<AppStateProvider?, bool>(
      (state) => state?.isLoading ?? false,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: AppLifecycle.instance.visible,
      child: child,
      builder: (context, visible, child) => _PetalClock(
        start: settings.shape,
        deferMotion: serviceBusy,
        enabled:
            visible &&
            settings.mode == BackgroundMode.expressive &&
            settings.animateShapes,
        child: ColoredBox(
          color: scheme.surface,
          child: Stack(
            fit: StackFit.expand,
            children: [
              IgnorePointer(
                child: !visible
                    ? const SizedBox.shrink()
                    : switch (settings.mode) {
                        BackgroundMode.plain => const SizedBox.shrink(),
                        BackgroundMode.expressive => PetalBackdrop(
                          shape: settings.shape,
                        ),
                        BackgroundMode.image => RepaintBoundary(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              picture(settings),
                              ColoredBox(color: scrim(scheme, settings.dim)),
                            ],
                          ),
                        ),
                      },
              ),
              child!,
            ],
          ),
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
    return ValueListenableBuilder<bool>(
      valueListenable: AppMemoryPolicy.constrained,
      builder: (context, constrained, _) {
        Widget picture = Image(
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
        // Retain the framing and scrim without a viewport-sized filter target.
        if (!constrained && wallpaper.blur > 0) {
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
      },
    );
  }

  static WallpaperImage imageProvider(
    String path, {
    double blur = 0,
    bool constrained = false,
  }) => WallpaperImage(
    path,
    blur >= 8 && constrained
        ? WallpaperImage.smallExtent
        : blur >= 8 || constrained
        ? WallpaperImage.blurredExtent
        : WallpaperImage.sharpExtent,
  );
}

class _PetalClock extends StatefulWidget {
  const _PetalClock({
    required this.enabled,
    required this.deferMotion,
    required this.start,
    required this.child,
  });
  final bool enabled;
  final bool deferMotion;
  final PetalShape start;
  final Widget child;

  @override
  State<_PetalClock> createState() => _PetalClockState();
}

class _PetalClockState extends State<_PetalClock>
    with SingleTickerProviderStateMixin {
  static const _period = Duration(seconds: 32);
  AnimationController? _motion;
  Timer? _slowClock;

  @override
  void initState() {
    super.initState();
    AppMemoryPolicy.underPressure.addListener(_pressureChanged);
    AppRenderPolicy.limited.addListener(_pressureChanged);
  }

  void _pressureChanged() => setState(_sync);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_PetalClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.start != oldWidget.start ||
        widget.enabled != oldWidget.enabled ||
        widget.deferMotion != oldWidget.deferMotion) {
      if (widget.start != oldWidget.start) _motion?.reset();
      _sync();
    }
  }

  void _sync() {
    _slowClock?.cancel();
    _slowClock = null;
    if (!widget.enabled ||
        !AppMotion.enabled(context) ||
        MediaQuery.highContrastOf(context) ||
        AppMemoryPolicy.underPressure.value ||
        widget.deferMotion) {
      _motion?.stop();
      return;
    }
    final motion = _motion ??= AnimationController(
      vsync: this,
      duration: _period,
    );
    if (AppRenderPolicy.limited.value) {
      motion.stop();
      final start = motion.value;
      const interval = AppRenderPolicy.limitedInterval;
      _slowClock = Timer.periodic(interval, (timer) {
        final elapsed = timer.tick * interval.inMilliseconds;
        motion.value = (start + elapsed / _period.inMilliseconds) % 1;
      });
      return;
    }
    if (!motion.isAnimating) motion.repeat();
  }

  @override
  void dispose() {
    AppMemoryPolicy.underPressure.removeListener(_pressureChanged);
    AppRenderPolicy.limited.removeListener(_pressureChanged);
    _slowClock?.cancel();
    _motion?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _PetalTimeline(
    progress:
        widget.enabled &&
            AppMotion.enabled(context) &&
            !MediaQuery.highContrastOf(context) &&
            !AppMemoryPolicy.underPressure.value
        ? _motion?.view ?? const AlwaysStoppedAnimation(0)
        : const AlwaysStoppedAnimation(0),
    child: widget.child,
  );
}

class _PetalTimeline extends InheritedWidget {
  const _PetalTimeline({required this.progress, required super.child});
  final Animation<double> progress;

  @override
  bool updateShouldNotify(_PetalTimeline oldWidget) =>
      progress != oldWidget.progress;
}

/// The wallpaper preview and background share a single clock. Only the two
/// clipped layers repaint. Cards and the router are outside their boundaries.
class PetalBackdrop extends StatelessWidget {
  const PetalBackdrop({super.key, required this.shape, this.preview = false});
  final PetalShape shape;
  final bool preview;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final progress =
        context
            .dependOnInheritedWidgetOfExactType<_PetalTimeline>()
            ?.progress ??
        const AlwaysStoppedAnimation<double>(0);
    final strength = MediaQuery.highContrastOf(context) ? .045 : .16;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = math.min(constraints.biggest.shortestSide, 440.0);
        Widget bloom(bool reverse) => Align(
          alignment: reverse
              ? const AlignmentDirectional(-1.24, .78)
              : const AlignmentDirectional(.96, -.56),
          child: ExpressiveShape.petals(
            key: !reverse && !preview
                ? const ValueKey('wallpaper-petals')
                : null,
            shape: shape,
            progress: progress,
            reverse: reverse,
            child: SizedBox.square(
              dimension: size * (reverse ? .65 : .97),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      (reverse ? scheme.tertiary : scheme.primary).withValues(
                        alpha: strength,
                      ),
                      scheme.secondary.withValues(alpha: strength * .35),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        return Stack(
          fit: StackFit.expand,
          children: [bloom(false), bloom(true)],
        );
      },
    );
  }
}
