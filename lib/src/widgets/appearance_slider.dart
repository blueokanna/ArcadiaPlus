import 'package:arcadia_expressive/material.dart';

import '../utils/animation_utils.dart';

class AppearanceSlider extends StatelessWidget {
  const AppearanceSlider({
    super.key,
    required this.icon,
    required this.label,
    this.description = '',
    required this.formatValue,
    required this.value,
    this.min = 0,
    required this.max,
    this.enabled = true,
    required this.onChanged,
    this.onChangeEnd,
  });

  final IconData icon;
  final String label;
  final String description;
  final String Function(double) formatValue;
  static String percent(double value) => '${(value * 100).round()}%';
  final double value;
  final double min;
  final double max;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final VoidCallback? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(
            child: Row(
              children: [
                Icon(
                  icon,
                  color: enabled ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(label, style: theme.textTheme.titleSmall)),
                const SizedBox(width: 8),
                Text(
                  formatValue(value),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.primary,
                  ),
                ),
              ],
            ),
          ),
          if (description.isNotEmpty)
            Text(
              description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          Slider(
            value: value,
            min: min,
            max: max,
            label: label,
            semanticFormatterCallback: formatValue,
            onChangeStart: enabled
                ? (_) => AnimationUtils.selectionHaptic()
                : null,
            onChangeEnd: enabled
                ? (_) {
                    AnimationUtils.selectionHaptic();
                    onChangeEnd?.call();
                  }
                : null,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}
