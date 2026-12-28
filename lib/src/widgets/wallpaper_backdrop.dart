import 'dart:io';
import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/wallpaper_provider.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

import '../utils/app_lifecycle.dart';
import '../utils/app_memory_policy.dart';

/// Draws the wallpaper behind [child], blurred and dimmed.
///
/// The blur is an [ui.ImageFilter] on the picture itself rather than a
/// [BackdropFilter] over it. Blurring what is behind a full-screen layer means
/// compositing the whole screen into an offscreen buffer every frame; blurring
/// the picture once is the same picture at a fraction of the cost, because the
/// only thing behind the interface here is the picture.
///
/// The layer is wrapped in a [RepaintBoundary] so scrolling a list on top of it
/// does not re-run the filter, and the picture is decoded at screen resolution
/// rather than at its own: a 12-megapixel photo is tens of megabytes of bitmap
/// for a background that is blurred anyway.
///
/// The user's framing — where the picture sits and how far it is magnified —
/// is applied here and by the settings preview through the same arithmetic, so
/// the preview is the result rather than an approximation of it.
class WallpaperBackdrop extends StatelessWidget {
  const WallpaperBackdrop({super.key, required this.child});

  /// The interface the wallpaper sits behind.
  final Widget child;

  /// Widest bitmap decoded for the background, in pixels.
  ///
  /// Above roughly this size the extra pixels are not visible after a blur of
  /// any reasonable radius, and the memory they cost is.
  static const int maxDecodeWidth = 2048;
  static const int maxBlurredDecodeExtent = 1024;

  @override
  Widget build(BuildContext context) {
    final wallpaper = context.select(
      (WallpaperProvider value) => value.settings,
    );
    return ValueListenableBuilder<bool>(
      valueListenable: AppLifecycle.instance.visible,
      child: child,
      builder: (context, visible, child) => Stack(
        fit: StackFit.expand,
        children: [
          if (visible && wallpaper.isVisible) _background(context, wallpaper),
          child!,
        ],
      ),
    );
  }

  static Widget _background(BuildContext context, WallpaperSettings wallpaper) {
    final scheme = Theme.of(context).colorScheme;
    final scrim =
        (Theme.of(context).brightness == Brightness.dark
                ? Colors.black
                : scheme.surface)
            .withValues(alpha: wallpaper.dim);

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          picture(context, wallpaper),
          ColoredBox(color: scrim),
        ],
      ),
    );
  }

  static Widget picture(
    BuildContext context,
    WallpaperSettings wallpaper, {
    Color errorColor = Colors.transparent,
  }) {
    final alignment = Alignment(wallpaper.alignmentX, wallpaper.alignmentY);
    Widget picture = ValueListenableBuilder<bool>(
      valueListenable: AppMemoryPolicy.constrained,
      builder: (context, constrained, _) => Image(
        image: imageProvider(
          context,
          wallpaper.imagePath!,
          zoom: wallpaper.zoom,
          blur: wallpaper.blur,
          constrained: constrained,
        ),
        fit: BoxFit.cover,
        alignment: alignment,
        filterQuality: FilterQuality.low,
        gaplessPlayback: !constrained,
        errorBuilder: (context, error, stackTrace) {
          debugPrint('Failed to draw the wallpaper: $error');
          return ColoredBox(color: errorColor);
        },
      ),
    );

    final zoom = wallpaper.zoom;
    if (zoom > WallpaperSettings.minZoom) {
      picture = ClipRect(
        child: Transform.scale(
          scale: zoom,
          alignment: alignment,
          child: picture,
        ),
      );
    }

    final blur = wallpaper.blur;
    if (blur > 0) {
      picture = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          // Sampling beyond the edge instead of fading it out: a blurred
          // picture whose border goes transparent would leave a visible frame
          // of whatever is behind it.
          tileMode: ui.TileMode.clamp,
        ),
        child: picture,
      );
    }
    return picture;
  }

  /// Both dimensions are bounded: a width-only decode can allocate an
  /// arbitrarily tall bitmap for a panoramic or stitched image. Preview and
  /// backdrop share the same key and keep the source aspect ratio.
  static ImageProvider imageProvider(
    BuildContext context,
    String path, {
    double zoom = 1,
    double blur = 0,
    bool constrained = false,
  }) {
    final mediaQuery = MediaQuery.maybeOf(context);
    // A visible blur suppresses the detail that zoomed decoding would add.
    // Keep one decode target while framing that image in the editor.
    final blurred = blur >= 8;
    final limit = constrained
        ? (blurred ? 768 : 1024)
        : (blurred ? maxBlurredDecodeExtent : maxDecodeWidth);
    final physical =
        (mediaQuery?.size.longestSide ?? 0) *
        (mediaQuery?.devicePixelRatio ?? 1) *
        (blurred || zoom < 1 ? 1 : zoom);
    final extent = physical.isFinite && physical > 0
        ? ((physical / 256).ceil() * 256).clamp(256, limit)
        : limit;
    return ResizeImage(
      FileImage(File(path)),
      width: extent,
      height: extent,
      policy: ResizeImagePolicy.fit,
    );
  }
}
