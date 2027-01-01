import 'dart:ui' as ui;

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../l10n/appearance_strings.dart';
import '../providers/navigation_preferences.dart';
import '../utils/animation_utils.dart';
import '../utils/app_memory_policy.dart';
import '../utils/navigation.dart';
import '../utils/platform_utils.dart';
import '../widgets/adaptive_list_tile.dart';
import '../widgets/appearance_slider.dart';
import '../widgets/navigation_bar.dart';
import '../widgets/page_insets.dart';
import '../widgets/settings_picker.dart';

class NavigationAppearanceScreen extends StatelessWidget {
  const NavigationAppearanceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<NavigationPreferences>();
    final style = prefs.value;
    final text = AppearanceStrings.of(context);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final bottom =
        style.bottomOnWide || !PlatformUtils.shouldUseSideNavigation(context);
    final material = style.effect == NavigationEffect.material;
    final translucent = style.effect.translucent;
    void toggleWide(bool value) {
      AnimationUtils.selectionHaptic();
      prefs.update(style.copyWith(bottomOnWide: value));
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(text.navigation),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
        actions: [
          IconButton(
            tooltip: text.reset,
            icon: const Icon(Icons.restore_rounded),
            onPressed: prefs.loading
                ? null
                : () {
                    AnimationUtils.selectionHaptic();
                    prefs.update(const NavigationAppearance());
                  },
          ),
        ],
      ),
      body: prefs.loading
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(
                  padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
                  children: [
                    NavigationPreview(appearance: style),
                    if (prefs.saveFailed)
                      Text(
                        l10n?.settingSaveFailed ??
                            'Could not save this setting.',
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    const SizedBox(height: 12),
                    Card(
                      semanticContainer: false,
                      elevation: 0,
                      child: Column(
                        children: [
                          SettingsPicker(
                            key: const ValueKey('navigation-effect'),
                            label: text.navigation,
                            leading: Icons.space_dashboard_outlined,
                            value: style.effect.name,
                            options: {
                              for (final effect in NavigationEffect.values)
                                effect.name: text.effect(effect),
                            },
                            onChanged: (name) => prefs.update(
                              style.copyWith(
                                effect: NavigationEffect.values.byName(name),
                              ),
                            ),
                          ),
                          if (translucent) ...[
                            ValueListenableBuilder<bool>(
                              valueListenable: AppMemoryPolicy.underPressure,
                              builder: (context, pressure, _) {
                                final hint = MediaQuery.highContrastOf(context)
                                    ? text.highContrast
                                    : pressure
                                    ? text.memoryWarning
                                    : !ui.ImageFilter.isShaderFilterSupported &&
                                          style.effect ==
                                              NavigationEffect.liquidGlass
                                    ? text.fallback
                                    : null;
                                if (hint == null) {
                                  return const SizedBox.shrink();
                                }
                                return Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    12,
                                  ),
                                  child: Text(
                                    hint,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                );
                              },
                            ),
                            const Divider(height: 1),
                            AppearanceSlider(
                              key: const ValueKey('navigation-blur'),
                              icon: Icons.blur_on_rounded,
                              label: l10n?.wallpaperBlur ?? 'Blur',
                              value: style.blur,
                              max: NavigationAppearance.maxBlur,
                              formatValue: (value) => 'σ ${value.round()}',
                              onChanged: (value) => prefs.update(
                                style.copyWith(blur: value.roundToDouble()),
                                preview: true,
                              ),
                              onChangeEnd: prefs.flush,
                            ),
                            AppearanceSlider(
                              key: const ValueKey('navigation-tint'),
                              icon: Icons.opacity_rounded,
                              label: text.tint,
                              value: style.tint,
                              max: 1,
                              formatValue: AppearanceSlider.percent,
                              onChanged: (value) => prefs.update(
                                style.copyWith(tint: value),
                                preview: true,
                              ),
                              onChangeEnd: prefs.flush,
                            ),
                          ],
                          if (!material)
                            AppearanceSlider(
                              key: const ValueKey('navigation-elasticity'),
                              icon: Icons.swipe_rounded,
                              label: text.elasticity,
                              value: style.elasticity,
                              max: 1,
                              formatValue: AppearanceSlider.percent,
                              onChanged: (value) => prefs.update(
                                style.copyWith(elasticity: value),
                                preview: true,
                              ),
                              onChangeEnd: prefs.flush,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Card(
                      semanticContainer: false,
                      elevation: 0,
                      child: Column(
                        children: [
                          MergeSemantics(
                            child: AdaptiveListTile(
                              title: Text(text.bottomOnWide),
                              leading: const Icon(Icons.view_sidebar_outlined),
                              trailing: Switch(
                                value: style.bottomOnWide,
                                onChanged: toggleWide,
                              ),
                              onTap: () => toggleWide(!style.bottomOnWide),
                            ),
                          ),
                          const Divider(height: 1),
                          AppearanceSlider(
                            key: const ValueKey('navigation-lift'),
                            icon: Icons.vertical_align_bottom_rounded,
                            label: text.lift,
                            enabled: bottom,
                            value: style.lift,
                            max: NavigationAppearance.maxLift,
                            formatValue: (value) => '${value.round()} dp',
                            onChanged: (value) => prefs.update(
                              style.copyWith(lift: value.roundToDouble()),
                              preview: true,
                            ),
                            onChangeEnd: prefs.flush,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
