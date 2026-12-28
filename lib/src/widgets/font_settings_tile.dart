import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/font_settings_provider.dart';
import '../services/font_pack.dart';
import '../theme/app_shapes.dart';
import 'adaptive_list_tile.dart';
import 'app_bottom_sheet.dart';

String _fontLabel(AppFontMode mode, bool zh) => switch (mode) {
  AppFontMode.system => zh ? '系统字体' : 'System font',
  AppFontMode.harmony => 'HarmonyOS Sans',
  AppFontMode.mixed => 'HarmonyOS Sans + Google Sans Flex',
  AppFontMode.imported => zh ? '导入字体' : 'Imported fonts',
};

class FontSettingsTile extends StatelessWidget {
  const FontSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FontSettingsProvider?>();
    if (settings == null) return const SizedBox.shrink();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final colors = Theme.of(context).colorScheme;
    return AdaptiveListTile(
      title: Text(zh ? '界面字体' : 'Interface font'),
      subtitle: Text(_fontLabel(settings.mode, zh)),
      leading: Icon(Icons.text_fields_rounded, color: colors.primary),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showAppBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (_) => ChangeNotifierProvider.value(
          value: settings,
          child: const _FontPicker(),
        ),
      ),
    );
  }
}

class _FontPicker extends StatefulWidget {
  const _FontPicker();

  @override
  State<_FontPicker> createState() => _FontPickerState();
}

class _FontPickerState extends State<_FontPicker> {
  String? _error;

  Future<void> _apply(Future<bool> Function() change) async {
    if (_error != null) setState(() => _error = null);
    try {
      if (await change() &&
          mounted &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } catch (error) {
      if (!mounted) return;
      final zh = Localizations.localeOf(context).languageCode == 'zh';
      setState(
        () => _error = switch (error) {
          PlatformException(code: 'limit') =>
            zh
                ? '请选择不超过 16 MiB 的字体文件或 ZIP 包。'
                : 'Choose a font file or ZIP package up to 16 MiB.',
          FontCapacityException() => zh ? '本次运行已加载的字体接近内存上限。请重启应用后再导入。' : 'The font memory budget is full. Restart the app to import another font.',
          FormatException() => zh ? '字体文件无效，或 ZIP 包中的字体超出导入限制。' : 'The font is invalid or the ZIP package exceeds the import limits.',
          _ => zh ? '无法读取或保存字体。' : 'Could not read or save the font.',
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<FontSettingsProvider>();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final importLabel = zh ? '选择字体文件' : 'Choose font file';
    final subtitles = {
      AppFontMode.system: zh ? '采用设备的界面字体' : 'Use the device interface font',
      AppFontMode.harmony: zh
          ? 'HarmonyOS Sans 显示中文、外文和数字'
          : 'HarmonyOS Sans for Chinese, other languages and numbers',
      AppFontMode.mixed: zh ? 'HarmonyOS Sans 显示中文，Google Sans Flex 显示外文和数字' : 'HarmonyOS Sans for Chinese, Google Sans Flex for other languages and numbers',
      AppFontMode.imported:
          settings.installedName ??
          (zh
              ? '选择 TTF、OTF 或 ZIP 字体包'
              : 'Choose a TTF, OTF or ZIP font package'),
    };
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                zh ? '界面字体' : 'Interface font',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 16),
              for (final mode in AppFontMode.values) ...[
                Material(
                  color: mode == settings.mode
                      ? colors.secondaryContainer
                      : colors.surfaceContainer,
                  shape: AppShapes.control,
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    enabled: !settings.busy,
                    selected: mode == settings.mode,
                    selectedColor: colors.onSecondaryContainer,
                    leading: Icon(
                      mode == settings.mode
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                    ),
                    title: Text(_fontLabel(mode, zh)),
                    subtitle: Text(
                      subtitles[mode]!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing:
                        mode == AppFontMode.imported &&
                            settings.installedName != null
                        ? IconButton(
                            tooltip: importLabel,
                            onPressed: settings.busy
                                ? null
                                : () => _apply(settings.importFont),
                            icon: const Icon(Icons.upload_file_outlined),
                          )
                        : null,
                    onTap: () => _apply(() => settings.select(mode)),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              if (settings.busy)
                LinearProgressIndicator(
                  semanticsLabel:
                      AppLocalizations.of(context)?.loading ?? 'Loading',
                ),
              if (_error case final error?)
                Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      error,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.error,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
