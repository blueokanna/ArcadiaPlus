import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../providers/theme_provider.dart';
import '../theme/app_motion.dart';
import '../utils/animation_utils.dart';
import 'settings_picker.dart';

class DynamicColorSettings extends StatelessWidget {
  const DynamicColorSettings({super.key, required this.provider});

  final ThemeProvider provider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final source = provider.colorSource;
    final missingWallpaper =
        source != DynamicColorSource.system &&
        !provider.wallpaperColorAvailable &&
        !provider.wallpaperColorLoading;
    final missingSystem =
        source != DynamicColorSource.wallpaper &&
        provider.dynamicColorAvailable == false;
    String? status;
    if (missingWallpaper || missingSystem) {
      status = zh ? '暂用当前主题配色。' : 'Using the current theme colours.';
      if (missingWallpaper && provider.dynamicColorAvailable == true) {
        status = zh
            ? '当前壁纸无法取色，使用系统配色。'
            : 'Wallpaper colour unavailable. Using system colours.';
      } else if (source == DynamicColorSource.mixed &&
          provider.wallpaperColorAvailable) {
        status = zh
            ? '系统配色不可用，使用壁纸色。'
            : 'System colours unavailable. Using wallpaper colours.';
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.palette_outlined),
          title: Text(l10n?.dynamicColors ?? 'Dynamic colours'),
          value: provider.useDynamicColors,
          onChanged: (enabled) {
            AnimationUtils.selectionHaptic();
            provider.setUseDynamicColors(enabled);
          },
        ),
        AppMotion.resize(
          context,
          alignment: Alignment.topCenter,
          child: provider.useDynamicColors
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SettingsPicker(
                      label: zh ? '配色来源' : 'Colour source',
                      value: source.name,
                      leading: Icons.color_lens_outlined,
                      options: {
                        'system': zh ? '系统配色' : 'System colours',
                        'wallpaper': zh ? '桌面壁纸' : 'Desktop wallpaper',
                        'mixed': zh
                            ? '系统与壁纸各 50%'
                            : 'System and wallpaper, 50% each',
                      },
                      onChanged: (value) => provider.setColorSource(
                        DynamicColorSource.values.byName(value),
                      ),
                    ),
                    if (status != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: Text(
                          status,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
