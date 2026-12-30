import 'package:arcadiaplus/src/widgets/app_bottom_sheet.dart';
import 'package:arcadia_expressive/material.dart';
import 'package:arcadiaplus/src/widgets/adaptive_button.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/theme_provider.dart';

import '../theme/palette_reference.dart';
import '../theme/app_shapes.dart';
import 'adaptive_dialog.dart';
import 'adaptive_list_tile.dart';
import 'custom_color_dialog.dart';
import 'dynamic_color_settings.dart';
import 'fluid_page.dart';

Future<void> showThemePicker(BuildContext context, ThemeProvider provider) {
  return showAppBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ThemePicker(provider: provider),
  );
}

class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key, required this.provider});
  final ThemeProvider provider;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: provider,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      final theme = Theme.of(context);
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final editable = !provider.useDynamicColors;
      final custom = provider.customColor;
      final customSelected =
          editable && provider.selectedTheme == ThemeProvider.customTheme;
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .75,
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              sliver: SliverToBoxAdapter(
                child: Text(
                  l10n?.themeStyle ?? 'Theme style',
                  style: theme.textTheme.titleLarge,
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  children: [
                    DynamicColorSettings(provider: provider),
                    Semantics(
                      selected: customSelected,
                      child: AdaptiveListTile(
                        title: Text(l10n?.customThemeColor ?? 'Custom colour'),
                        subtitle: custom == null
                            ? null
                            : Text(CustomColorDialog.hex(custom)),
                        leading: custom == null || !editable
                            ? const Icon(Icons.colorize_outlined)
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: custom,
                                  border: Border.all(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                                child: const SizedBox.square(dimension: 24),
                              ),
                        trailing: Icon(
                          customSelected
                              ? Icons.check_circle
                              : Icons.chevron_right,
                        ),
                        enabled: editable,
                        onTap: editable
                            ? () => _chooseCustomColor(context, provider)
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final columns =
                      constraints.crossAxisExtent >= 280 && scale < 1.5 ? 2 : 1;
                  return SliverGrid.builder(
                    itemCount: provider.availableThemes.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent: 110 + 56 * scale,
                    ),
                    itemBuilder: (context, index) {
                      final name = provider.availableThemes[index];
                      final colors = provider.getThemePreviewScheme(
                        name,
                        theme.brightness,
                      );
                      final selected =
                          editable && provider.selectedTheme == name;
                      return MotionSection(
                        index: index ~/ columns,
                        child: Semantics(
                          selected: selected,
                          child: AdaptiveButton(
                            onPressed: !editable
                                ? null
                                : () {
                                    provider.setTheme(name);
                                    Navigator.of(context).pop();
                                  },
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.all(12),
                              backgroundColor: colors.surfaceContainerHigh,
                              foregroundColor: colors.onSurface,
                              shape: RoundedRectangleBorder(
                                borderRadius: AppShapes.extraLarge,
                              ),
                              side: BorderSide(
                                color: selected
                                    ? colors.primary
                                    : colors.outlineVariant,
                                width: selected ? 2 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ClipRRect(
                                  borderRadius: AppShapes.medium,
                                  child: SizedBox(
                                    height: 40,
                                    child: Row(
                                      children: [
                                        for (final color in [
                                          colors.primary,
                                          colors.secondary,
                                          colors.tertiary,
                                        ])
                                          Expanded(
                                            child: ColoredBox(
                                              color: editable
                                                  ? color
                                                  : Color.lerp(
                                                      color,
                                                      theme
                                                          .colorScheme
                                                          .surfaceContainerHigh,
                                                      .5,
                                                    )!,
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        l10n?.paletteName(name) ??
                                            provider.getThemeDisplayName(name),
                                        maxLines: 2,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              color: editable
                                                  ? colors.onSurface
                                                  : null,
                                            ),
                                      ),
                                    ),
                                    if (selected) ...[
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.check_circle,
                                        size: 20,
                                        color: colors.primary,
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  PaletteReference.forTheme(name).label,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: editable
                                        ? colors.onSurfaceVariant
                                        : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              sliver: SliverToBoxAdapter(
                child: Text(
                  l10n?.paletteScreenNote ??
                      'Screen colors adapted from the supplied print chart.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

Future<void> _chooseCustomColor(
  BuildContext context,
  ThemeProvider provider,
) async {
  final seed = provider.customColor ?? Theme.of(context).colorScheme.primary;
  final color = await AdaptiveDialog.show<Color>(
    context: context,
    builder: (_) => CustomColorDialog(seed: seed),
  );
  if (color == null || !context.mounted || provider.useDynamicColors) return;
  provider.setCustomColor(color);
  Navigator.of(context).pop();
}
