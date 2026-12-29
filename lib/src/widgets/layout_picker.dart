import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../providers/layout_preferences.dart';
import '../utils/settings_feedback.dart';
import 'settings_picker.dart';

class LayoutPicker extends StatelessWidget {
  const LayoutPicker({super.key, required this.page, this.toolbar = false});

  final LayoutPage page;
  final bool toolbar;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<LayoutPreferences?>();
    if (settings == null) return const SizedBox.shrink();
    final layout = settings.layout(page);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final label = switch (page) {
      LayoutPage.proxies => zh ? '节点布局' : 'Node layout',
      LayoutPage.profileImport => zh ? '添加配置布局' : 'Add Profile layout',
    };
    final icon = layout == ViewLayout.list
        ? Icons.view_list_rounded
        : Icons.grid_view_rounded;
    return SettingsPicker(
      label: label,
      value: layout.name,
      leading: toolbar ? null : icon,
      triggerIcon: toolbar ? icon : null,
      options: {
        'automatic': zh ? '自动' : 'Automatic',
        'list': zh ? '列表' : 'List',
        'grid': zh ? '网格' : 'Grid',
      },
      onChanged: (value) => saveSetting(
        context,
        settings.setLayout(page, ViewLayout.values.byName(value)),
      ),
    );
  }
}
