import 'package:arcadia_expressive/material.dart';

import '../theme/app_shapes.dart';

/// The same surface, spacing and numeric styles are used in every dashboard
/// section. Tonal contrast carries the hierarchy without a shadow per tile.
abstract final class DashboardStyle {
  static const gap = 8.0;
  static const contentGap = 10.0;
  static const sectionGap = 12.0;
  static const sectionPadding = EdgeInsets.all(16);
  static const tilePadding = EdgeInsets.symmetric(horizontal: 12, vertical: 9);
  static const figures = [FontFeature.tabularFigures()];

  static Color metricFill(ColorScheme colors, {required bool download}) =>
      Color.alphaBlend(
        (download ? colors.primary : colors.tertiary).withValues(
          alpha: colors.brightness == Brightness.light ? .105 : .16,
        ),
        colors.surfaceContainerLow,
      );

  static TextStyle? number(TextStyle? style, Color color) => style?.copyWith(
    color: color,
    fontWeight: FontWeight.w700,
    fontFeatures: figures,
  );
}

class DashboardSurface extends StatelessWidget {
  const DashboardSurface({super.key, required this.child, this.color});
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => Card(
    elevation: 0,
    color: color,
    shape: AppShapes.card,
    margin: EdgeInsets.zero,
    child: Padding(
      padding: MediaQuery.sizeOf(context).width < 600
          ? const EdgeInsets.symmetric(horizontal: 14, vertical: 12)
          : DashboardStyle.sectionPadding,
      child: child,
    ),
  );
}

class DashboardHeading extends StatelessWidget {
  const DashboardHeading({
    super.key,
    required this.title,
    required this.icon,
    this.action,
  });
  final String title;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 36),
      child: Row(
        spacing: DashboardStyle.gap,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.primaryContainer,
              borderRadius: const BorderRadiusDirectional.only(
                topStart: Radius.circular(16),
                bottomEnd: Radius.circular(16),
                topEnd: Radius.circular(9),
                bottomStart: Radius.circular(9),
              ),
            ),
            child: SizedBox.square(
              dimension: 36,
              child: Icon(icon, size: 21, color: c.onPrimaryContainer),
            ),
          ),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
