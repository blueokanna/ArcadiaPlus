import 'package:arcadia_expressive/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arcadiaplus/src/theme/app_shapes.dart';
import 'package:arcadiaplus/src/theme/app_theme.dart';
import 'package:arcadiaplus/src/widgets/wallpaper_backdrop.dart';

void main() {
  test('application theme uses Material 3 and bundled Google Sans Flex', () {
    final theme = AppTheme.createTheme(AppTheme.defaultTheme, Brightness.light);

    expect(theme.useMaterial3, isTrue);
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Google Sans Flex');
  });

  test('Material surfaces use the shared shape hierarchy', () {
    final theme = AppTheme.createTheme(AppTheme.defaultTheme, Brightness.dark);

    expect(theme.cardTheme.shape, AppShapes.card);
    expect(theme.dialogTheme.shape, AppShapes.dialog);
    expect(theme.bottomSheetTheme.shape, AppShapes.bottomSheet);
    expect(theme.floatingActionButtonTheme.shape, AppShapes.floatingAction);
    expect(
      theme.filledButtonTheme.style?.shape?.resolve(<WidgetState>{}),
      AppShapes.pill,
    );
  });

  test('the same theme is built once', () {
    expect(
      identical(
        AppTheme.createTheme(AppTheme.oceanTheme, Brightness.dark),
        AppTheme.createTheme(AppTheme.oceanTheme, Brightness.dark),
      ),
      isTrue,
    );
  });

  group('wallpaper surfaces', () {
    test('wallpaper preserves foreground contrast at minimum dimming', () {
      for (final brightness in Brightness.values) {
        final extreme = brightness == Brightness.light
            ? Colors.black
            : Colors.white;
        for (final name in AppTheme.allThemes) {
          final colors = AppTheme.createTheme(name, brightness).colorScheme;
          final veil = WallpaperBackdrop.scrim(colors, 0);
          final back = Color.alphaBlend(veil, extreme).computeLuminance();
          for (final foreground in [
            colors.onSurface,
            colors.onSurfaceVariant,
            colors.primary,
            colors.error,
          ]) {
            final front = foreground.computeLuminance();
            final contrast = front > back
                ? (front + .05) / (back + .05)
                : (back + .05) / (front + .05);
            expect(
              contrast,
              greaterThanOrEqualTo(4.5),
              reason: '$name $brightness $foreground',
            );
          }
          expect(WallpaperBackdrop.scrim(colors, .8).a, greaterThan(veil.a));
        }
      }
    });

    test('background layers become veils and the base theme stays intact', () {
      final base = AppTheme.createTheme(
        AppTheme.defaultTheme,
        Brightness.light,
      );
      final wallpapered = AppTheme.withTranslucentSurfaces(base);

      expect(wallpapered.scaffoldBackgroundColor, Colors.transparent);
      expect(
        wallpapered.cardTheme.color?.a,
        closeTo(AppTheme.wallpaperSurfaceAlpha, 0.001),
      );
      expect(
        wallpapered.extension<WallpaperSurface>()?.alpha,
        AppTheme.wallpaperSurfaceAlpha,
      );

      // The theme the rest of the app builds from is not mutated.
      expect(base.scaffoldBackgroundColor, base.colorScheme.surface);
      expect(base.cardTheme.color, base.colorScheme.surfaceContainerLow);
    });

    test('deriving twice from one base returns the same instance', () {
      final base = AppTheme.createTheme(AppTheme.defaultTheme, Brightness.dark);

      expect(
        identical(
          AppTheme.withTranslucentSurfaces(base),
          AppTheme.withTranslucentSurfaces(base),
        ),
        isTrue,
      );
    });

    test('deriving from a derived theme does not stack veils', () {
      final base = AppTheme.createTheme(AppTheme.defaultTheme, Brightness.dark);
      final twice = AppTheme.withTranslucentSurfaces(
        AppTheme.withTranslucentSurfaces(base),
      );

      expect(
        twice.cardTheme.color?.a,
        closeTo(AppTheme.wallpaperSurfaceAlpha, 0.001),
      );
      expect(
        twice.extension<WallpaperSurface>()?.alpha,
        AppTheme.wallpaperSurfaceAlpha,
      );
    });
  });
}
