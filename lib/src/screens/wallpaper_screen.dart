import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../l10n/appearance_strings.dart';
import '../providers/wallpaper_provider.dart';
import '../services/storage_service.dart';
import '../theme/app_theme.dart';
import '../theme/app_typography.dart';
import '../utils/animation_utils.dart';
import '../utils/app_lifecycle.dart';
import '../utils/navigation.dart';
import '../utils/settings_feedback.dart';
import '../widgets/adaptive_dialog.dart';
import '../widgets/adaptive_list_tile.dart';
import '../widgets/appearance_slider.dart';
import '../widgets/expressive_shape.dart';
import '../widgets/page_insets.dart';
import '../widgets/settings_picker.dart';
import '../widgets/wallpaper_backdrop.dart';

/// Wallpaper settings, with a preview of the result.
///
/// The preview is the point of the screen: blur and dim are numbers until they
/// are seen against a surface the app actually draws, so the picture is shown
/// under a real card rather than described in a subtitle.
class WallpaperScreen extends StatelessWidget {
  const WallpaperScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.wallpaperScreenTitle ?? 'Wallpaper and appearance'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
      ),
      body: Consumer<WallpaperProvider>(
        builder: (context, wallpaper, child) {
          if (!WallpaperProvider.isSupported) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.image_not_supported_outlined,
                      size: 56,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      l10n?.wallpaperUnsupported ??
                          'Wallpaper is not supported on this platform',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
            );
          }

          final strings = AppearanceStrings.of(context);
          final settings = wallpaper.settings;
          final editable = !wallpaper.isPicking && !wallpaper.isLoading;
          return ListView(
            padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: AppLifecycle.instance.visible,
                child: _FramingPreview(wallpaper: wallpaper),
                builder: (context, visible, preview) => SizedBox(
                  height: settings.isVisible ? 220 : 184,
                  child: visible ? preview : null,
                ),
              ),
              if (wallpaper.saveFailed)
                Text(
                  l10n?.settingSaveFailed ?? 'Could not save this setting.',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (settings.isVisible) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    l10n?.wallpaperRepositionHint ??
                        'Drag the preview to reposition; pinch to zoom',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Card(
                semanticContainer: false,
                elevation: 0,
                child: Column(
                  children: [
                    SettingsPicker(
                      key: const ValueKey('background-mode'),
                      label: strings.background,
                      leading: Icons.wallpaper_rounded,
                      value: settings.mode.name,
                      options: {
                        for (final mode in BackgroundMode.values)
                          mode.name: strings.mode(mode),
                      },
                      onChanged: !editable
                          ? null
                          : (name) {
                              final mode = BackgroundMode.values.byName(name);
                              if (mode == BackgroundMode.image &&
                                  !settings.hasImage) {
                                _pick(context, wallpaper);
                              } else {
                                saveSetting(
                                  context,
                                  wallpaper.setBackground(mode: mode),
                                );
                              }
                            },
                    ),
                    if (settings.mode == BackgroundMode.expressive) ...[
                      const Divider(height: 1),
                      _PetalControls(wallpaper: wallpaper, enabled: editable),
                    ],
                    const Divider(height: 1),
                    AdaptiveListTile(
                      title: Text(
                        wallpaper.settings.hasImage
                            ? (l10n?.wallpaperChange ?? 'Change image')
                            : (l10n?.wallpaperChoose ?? 'Choose image'),
                      ),
                      subtitle: wallpaper.imagePath == null
                          ? null
                          : Text(
                              wallpaper.imagePath!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AppTypography.codeFamily,
                                fontSize: 12,
                              ),
                            ),
                      leading: _icon(context, Icons.image_outlined),
                      trailing: wallpaper.isPicking
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right),
                      enabled: editable,
                      onTap: () => _pick(context, wallpaper),
                    ),
                    if (wallpaper.settings.hasImage) ...[
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      AdaptiveListTile(
                        title: Text(
                          l10n?.wallpaperRemove ?? 'Remove wallpaper',
                        ),
                        leading: Icon(
                          Icons.delete_outline,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        enabled: editable,
                        onTap: () => _confirmRemoval(context, wallpaper),
                      ),
                    ],
                  ],
                ),
              ),
              if (settings.isVisible) ...[
                const SizedBox(height: 8),
                Card(
                  semanticContainer: false,
                  elevation: 0,
                  child: Column(
                    children: [
                      AppearanceSlider(
                        icon: Icons.blur_on_outlined,
                        label: l10n?.wallpaperBlur ?? 'Blur',
                        description: l10n?.wallpaperBlurDesc ?? '',
                        formatValue: (value) => '${value.round()}',
                        value: wallpaper.blur,
                        max: WallpaperSettings.maxBlur,
                        enabled: editable,
                        onChanged: wallpaper.setBlur,
                        onChangeEnd: wallpaper.flush,
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      AppearanceSlider(
                        icon: Icons.brightness_4_outlined,
                        label: l10n?.wallpaperDim ?? 'Dim',
                        description: l10n?.wallpaperDimDesc ?? '',
                        formatValue: AppearanceSlider.percent,
                        value: wallpaper.dim,
                        max: WallpaperSettings.maxDim,
                        enabled: editable,
                        onChanged: wallpaper.setDim,
                        onChangeEnd: wallpaper.flush,
                      ),
                      const Divider(height: 1, indent: 16, endIndent: 16),
                      AppearanceSlider(
                        icon: Icons.zoom_out_map_outlined,
                        label: l10n?.wallpaperZoom ?? 'Zoom',
                        description: '',
                        formatValue: (value) => '${value.toStringAsFixed(1)}×',
                        value: wallpaper.zoom,
                        min: WallpaperSettings.minZoom,
                        max: WallpaperSettings.maxZoom,
                        enabled: editable,
                        onChanged: wallpaper.setZoom,
                        onChangeEnd: wallpaper.flush,
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }

  static Widget _icon(BuildContext context, IconData icon) =>
      Icon(icon, color: Theme.of(context).colorScheme.primary);

  Future<void> _pick(BuildContext context, WallpaperProvider wallpaper) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);

    await wallpaper.pickImage();
    if (!context.mounted || wallpaper.lastError == null) return;

    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n?.wallpaperFailed ?? 'That image could not be read.'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _confirmRemoval(
    BuildContext context,
    WallpaperProvider wallpaper,
  ) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await AdaptiveDialog.show<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n?.wallpaperRemove ?? 'Remove wallpaper'),
        content: Text(l10n?.wallpaperRemoveConfirm ?? ''),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l10n?.delete ?? 'Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    await wallpaper.clearImage();
    if (!context.mounted || wallpaper.lastError == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n?.settingSaveFailed ?? 'Could not save this setting.',
        ),
      ),
    );
  }
}

/// The picture with its framing, blur and dim applied, shown under a real
/// card — and draggable, because framing is a gesture, not a number.
///
/// The arithmetic here is the backdrop's: same fit, same alignment, and the
/// same scale about that alignment. What the preview shows is therefore the
/// result, not an approximation of it.
class _FramingPreview extends StatefulWidget {
  const _FramingPreview({required this.wallpaper});

  final WallpaperProvider wallpaper;

  @override
  State<_FramingPreview> createState() => _FramingPreviewState();
}

class _FramingPreviewState extends State<_FramingPreview> {
  double _gestureZoom = WallpaperSettings.minZoom;
  Offset _gestureAlignment = Offset.zero;
  Offset _gestureFocalPoint = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final wallpaper = widget.wallpaper;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final settings = wallpaper.settings;

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: !settings.isVisible
          ? Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: scheme.surface),
                if (settings.mode == BackgroundMode.expressive)
                  PetalBackdrop(shape: settings.shape, preview: true),
                _previewCard(context),
              ],
            )
          : LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                onDoubleTap: wallpaper.resetFraming,
                onScaleEnd: (_) => wallpaper.flush(),
                onScaleStart: (details) {
                  _gestureZoom = wallpaper.zoom;
                  _gestureAlignment = Offset(
                    wallpaper.alignmentX,
                    wallpaper.alignmentY,
                  );
                  _gestureFocalPoint = details.localFocalPoint;
                },
                onScaleUpdate: (details) {
                  final pan = details.localFocalPoint - _gestureFocalPoint;
                  wallpaper.setFraming(
                    alignmentX:
                        _gestureAlignment.dx -
                        (constraints.maxWidth <= 0
                            ? 0
                            : 2 * pan.dx / constraints.maxWidth),
                    alignmentY:
                        _gestureAlignment.dy -
                        (constraints.maxHeight <= 0
                            ? 0
                            : 2 * pan.dy / constraints.maxHeight),
                    zoom: _gestureZoom * details.scale,
                  );
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    WallpaperBackdrop.picture(
                      wallpaper.settings,
                      errorColor: scheme.surfaceContainerHighest,
                    ),
                    ColoredBox(
                      color: WallpaperBackdrop.scrim(scheme, wallpaper.dim),
                    ),
                    _previewCard(context),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: IconButton(
                        tooltip: l10n?.wallpaperResetFraming ?? 'Reset framing',
                        onPressed: wallpaper.resetFraming,
                        icon: const Icon(Icons.center_focus_strong_outlined),
                        style: IconButton.styleFrom(
                          backgroundColor: scheme.surface.withValues(
                            alpha: 0.6,
                          ),
                          foregroundColor: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// The card that demonstrates what the interface looks like over the
  /// wallpaper, shown in both states: with no picture chosen it is still the
  /// explanation of what a picture would do.
  Widget _previewCard(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final veil = theme.extension<WallpaperSurface>();
    final l10n = AppLocalizations.of(context);

    return Align(
      alignment: const AlignmentDirectional(-.8, .72),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Card(
          elevation: 0,
          color:
              veil?.veil(scheme.surfaceContainerLow) ??
              scheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.wallpaper_rounded, color: scheme.primary),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    l10n?.wallpaperPreview ?? 'Preview',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PetalControls extends StatelessWidget {
  const _PetalControls({required this.wallpaper, required this.enabled});
  final WallpaperProvider wallpaper;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strings = AppearanceStrings.of(context);
    final settings = wallpaper.settings;
    void toggle(bool value) {
      AnimationUtils.selectionHaptic();
      saveSetting(context, wallpaper.setBackground(animateShapes: value));
    }

    return Column(
      children: [
        MergeSemantics(
          child: AdaptiveListTile(
            title: Text(strings.animate),
            leading: const Icon(Icons.animation_rounded),
            enabled: enabled,
            trailing: Switch(
              key: const ValueKey('animate-petals'),
              value: settings.animateShapes,
              onChanged: enabled ? toggle : null,
            ),
            onTap: () => toggle(!settings.animateShapes),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final shape in PetalShape.values)
                IconButton.filledTonal(
                  key: ValueKey('petal-${shape.name}'),
                  tooltip: strings.shape(shape),
                  isSelected: shape == settings.shape,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(52, 52),
                    backgroundColor: shape == settings.shape
                        ? scheme.primary
                        : scheme.surfaceContainerHighest,
                  ),
                  icon: ExpressiveShape.petals(
                    shape: shape,
                    progress: const AlwaysStoppedAnimation(0),
                    child: SizedBox.square(
                      dimension: 32,
                      child: ColoredBox(
                        color: shape == settings.shape
                            ? scheme.onPrimary
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  onPressed: !enabled
                      ? null
                      : () {
                          if (shape == settings.shape) return;
                          AnimationUtils.selectionHaptic();
                          saveSetting(
                            context,
                            wallpaper.setBackground(shape: shape),
                          );
                        },
                ),
            ],
          ),
        ),
      ],
    );
  }
}
