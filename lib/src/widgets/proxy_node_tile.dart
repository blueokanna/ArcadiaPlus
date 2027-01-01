import 'package:arcadia_expressive/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:arcadiaplus/src/theme/app_motion.dart';
import 'package:arcadiaplus/src/theme/app_shapes.dart';
import 'package:arcadiaplus/src/widgets/adaptive_button.dart';

import 'expressive_shape.dart';
import 'region_flag.dart';

/// Material owns focus, keyboard activation, ink and disabled semantics.
/// Selection changes color without changing the card's geometry.
class ProxyNodeTile extends StatelessWidget {
  const ProxyNodeTile({
    super.key,
    required this.name,
    required this.subtitle,
    required this.selected,
    required this.onPressed,
    this.latency,
    this.failed = false,
    this.icon = Icons.public_rounded,
    this.countryCode,
    this.selectable = true,
    this.milliseconds,
    this.onLongPress,
    this.testActionLabel,
    this.probing = false,
  });

  final String name;
  final String subtitle;
  final bool selected;
  final VoidCallback? onPressed;
  final String? latency;
  final bool failed;
  final IconData icon;
  final String? countryCode;
  final bool selectable;
  final int? milliseconds;
  final VoidCallback? onLongPress;
  final String? testActionLabel;
  final bool probing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final foreground = selected
        ? colors.onSecondaryContainer
        : colors.onSurface;
    return Semantics(
      selected: selected,
      customSemanticsActions: {
        if (onLongPress != null && testActionLabel != null)
          CustomSemanticsAction(label: testActionLabel!): onLongPress!,
      },
      child: AdaptiveButton(
        onPressed: onPressed,
        onLongPress: onLongPress,
        style: ButtonStyle(
          animationDuration: AppMotion.duration(context, AppMotion.short),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(12)),
          minimumSize: const WidgetStatePropertyAll(Size(48, 96)),
          alignment: Alignment.centerLeft,
          shape: const WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: AppShapes.large),
          ),
          elevation: const WidgetStatePropertyAll(0),
          backgroundColor: WidgetStatePropertyAll(
            selected ? colors.secondaryContainer : colors.surfaceContainerLow,
          ),
          foregroundColor: WidgetStatePropertyAll(foreground),
          side: WidgetStatePropertyAll(
            BorderSide(
              color: selected
                  ? colors.primary
                  : colors.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 200;
            final nameLabel = Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.titleSmall?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            );
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AnimatedExpressiveShape(
                      progress: selected ? 1 : 0,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: selected
                              ? colors.primary
                              : colors.surfaceContainer,
                        ),
                        child: Center(
                          child: RegionFlag(
                            countryCode: countryCode,
                            fallback: Icon(
                              icon,
                              size: 19,
                              color: selected
                                  ? colors.onPrimary
                                  : colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (compact)
                      const Spacer()
                    else ...[
                      const SizedBox(width: 10),
                      Expanded(child: nameLabel),
                    ],
                    const SizedBox(width: 8),
                    if (selectable)
                      Icon(
                        selected
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                        size: 22,
                        color: selected ? colors.secondary : colors.outline,
                      ),
                  ],
                ),
                if (compact) ...[const SizedBox(height: 8), nameLabel],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.labelMedium?.copyWith(
                        color: selected
                            ? colors.onSecondaryContainer
                            : colors.onSurfaceVariant,
                      ),
                    ),
                    if (latency != null)
                      LatencyBadge(
                        text: latency!,
                        milliseconds: milliseconds,
                        failed: failed,
                        probing: probing,
                      ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class LatencyBadge extends StatelessWidget {
  const LatencyBadge({
    super.key,
    required this.text,
    this.milliseconds,
    this.failed = false,
    this.probing = false,
  });

  final String text;
  final int? milliseconds;
  final bool failed;
  final bool probing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground, icon) = switch ((
      probing,
      failed,
      milliseconds,
    )) {
      (true, _, _) => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
        Icons.more_horiz_rounded,
      ),
      (_, true, _) => (
        colors.errorContainer,
        colors.onErrorContainer,
        Icons.error_outline_rounded,
      ),
      (_, _, null) => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
        Icons.speed_rounded,
      ),
      (_, _, int ms) when ms < 250 => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
        Icons.bolt_rounded,
      ),
      (_, _, int ms) when ms < 600 => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
        Icons.speed_rounded,
      ),
      _ => (colors.tertiary, colors.onTertiary, Icons.hourglass_bottom_rounded),
    };
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.short),
      curve: AppMotion.standardCurve,
      decoration: ShapeDecoration(color: background, shape: AppShapes.pill),
      padding: const EdgeInsetsDirectional.fromSTEB(7, 3, 8, 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 4,
        children: [
          Icon(icon, size: 13, color: foreground),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
