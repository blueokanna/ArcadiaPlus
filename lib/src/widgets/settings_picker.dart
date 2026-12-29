import 'package:arcadia_expressive/material.dart';

import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import '../utils/animation_utils.dart';
import 'adaptive_list_tile.dart';
import 'page_menu.dart';

/// Presents a short list of settings without reserving space for a text field.
class SettingsPicker extends StatelessWidget {
  const SettingsPicker({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.leading,
    this.triggerIcon,
    this.stretch = false,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String>? onChanged;
  final IconData? leading;
  final IconData? triggerIcon;
  final bool stretch;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final picker = PageMenu(
      enabled: onChanged != null,
      items: [
        for (final entry in options.entries)
          Semantics(
            selected: entry.key == value,
            child: MenuItemButton(
              onPressed: () {
                if (entry.key == value) return;
                AnimationUtils.selectionHaptic();
                onChanged?.call(entry.key);
              },
              style: MenuItemButton.styleFrom(
                minimumSize: const Size(0, 48),
                shape: const RoundedRectangleBorder(
                  borderRadius: AppShapes.medium,
                ),
                backgroundColor: entry.key == value
                    ? colors.secondaryContainer
                    : null,
                foregroundColor: entry.key == value
                    ? colors.onSecondaryContainer
                    : colors.onSurface,
              ),
              leadingIcon: SizedBox(
                width: 18,
                child: entry.key == value
                    ? const Icon(Icons.check_rounded, size: 18)
                    : null,
              ),
              child: Text(entry.value),
            ),
          ),
      ],
      builder: _trigger,
    );
    return leading == null && triggerIcon == null && !stretch
        ? Align(alignment: AlignmentDirectional.centerStart, child: picker)
        : picker;
  }

  Widget _trigger(BuildContext context, VoidCallback? toggle, bool open) {
    final colors = Theme.of(context).colorScheme;
    final selection = options[value] ?? value;
    final chevron = AnimatedRotation(
      turns: open ? .5 : 0,
      duration: AppMotion.duration(context, AppMotion.short),
      curve: AppMotion.standardCurve,
      child: const Icon(Icons.expand_more_rounded, size: 20),
    );
    if (triggerIcon case final icon?) {
      return IconButton(onPressed: toggle, tooltip: label, icon: Icon(icon));
    }
    if (leading case final icon?) {
      return AdaptiveListTile(
        title: Text(label),
        subtitle: Text(selection),
        leading: Icon(icon, color: colors.primary),
        trailing: chevron,
        enabled: toggle != null,
        onTap: toggle,
      );
    }
    return Tooltip(
      message: label,
      child: TextButton(
        onPressed: toggle,
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          backgroundColor: colors.secondaryContainer,
          foregroundColor: colors.onSecondaryContainer,
          disabledBackgroundColor: colors.onSurface.withValues(alpha: .08),
          padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 10, 8),
          shape: stretch ? AppShapes.largeControl : AppShapes.pill,
        ),
        child: Row(
          mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
          spacing: 8,
          children: [
            Flexible(
              fit: stretch ? FlexFit.tight : FlexFit.loose,
              child: Text(selection),
            ),
            chevron,
          ],
        ),
      ),
    );
  }
}
