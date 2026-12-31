import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import '../utils/animation_utils.dart';
import 'dashboard_surface.dart';
import 'expressive_shape.dart';
import 'material_press.dart';
import 'memory_usage_tile.dart';
import 'spring_motion.dart';

class StatusCard extends StatelessWidget {
  const StatusCard({
    super.key,
    required this.isRunning,
    required this.isLoading,
    required this.onStartStop,
    this.statusUnavailable = false,
    this.setupAction,
    this.hint,
    this.error,
    this.errorAction,
    this.startingLabel,
    this.stats,
  });

  final bool isRunning, isLoading, statusUnavailable;
  final VoidCallback onStartStop;
  final String? setupAction, hint, error, startingLabel;
  final Widget? errorAction, stats;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final running = isRunning && !statusUnavailable;
    final status = isLoading
        ? (isRunning ? l10n.stopping : startingLabel ?? l10n.starting)
        : statusUnavailable
        ? l10n.vpnStatusUnavailable
        : running
        ? l10n.running
        : l10n.stopped;
    final action = isRunning
        ? l10n.stopService
        : setupAction ?? l10n.startService;
    final (fill, ink, icon) = switch ((statusUnavailable, isLoading, running)) {
      (true, false, _) => (
        c.errorContainer,
        c.onErrorContainer,
        Icons.info_outline_rounded,
      ),
      (_, true, _) => (
        c.secondaryContainer,
        c.onSecondaryContainer,
        Icons.hourglass_top_rounded,
      ),
      (_, _, true) => (
        c.primaryContainer,
        c.onPrimaryContainer,
        Icons.check_rounded,
      ),
      _ => (
        c.surfaceContainerHigh,
        c.onSurfaceVariant,
        Icons.power_settings_new_rounded,
      ),
    };
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.dashboardEngine,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Semantics(
              liveRegion: true,
              child: DecoratedBox(
                decoration: ShapeDecoration(color: fill, shape: AppShapes.pill),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Icon(icon, size: 16, color: ink),
                      Flexible(
                        child: Text(
                          status,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (hint case final detail?)
          Text(
            detail,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
        if (running) ?stats,
      ],
    );
    final control = _EngineButton(
      label: action,
      busy: isLoading,
      running: running,
      icon: isLoading
          ? Icons.hourglass_top_rounded
          : isRunning
          ? Icons.stop_rounded
          : setupAction != null
          ? Icons.add_rounded
          : Icons.play_arrow_rounded,
      onPressed: onStartStop,
    );
    return DashboardSurface(
      color: Color.alphaBlend(
        c.primary.withValues(alpha: running ? .16 : .08),
        theme.cardTheme.color ?? c.surfaceContainerLow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        spacing: DashboardStyle.contentGap,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
              final inline = constraints.maxWidth >= 292 * scale;
              if (!inline) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: DashboardStyle.contentGap,
                  children: [heading, control],
                );
              }
              return Row(
                spacing: DashboardStyle.contentGap,
                children: [
                  if (constraints.maxWidth >= 476 * scale)
                    AnimatedExpressiveShape(
                      progress: isLoading
                          ? .45
                          : running
                          ? 1
                          : 0,
                      pair: ExpressiveShapePair.empty,
                      child: ColoredBox(
                        color: running ? c.primary : c.secondaryContainer,
                        child: SizedBox.square(
                          dimension: 60,
                          child: Icon(
                            running
                                ? Icons.verified_user_rounded
                                : Icons.shield_outlined,
                            color: running
                                ? c.onPrimary
                                : c.onSecondaryContainer,
                            size: 30,
                          ),
                        ),
                      ),
                    ),
                  Expanded(child: heading),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: constraints.maxWidth * .48,
                    ),
                    child: control,
                  ),
                ],
              );
            },
          ),
          const MemoryUsageTile(),
          if (error != null)
            Semantics(
              liveRegion: true,
              child: SelectableText(
                error!,
                style: theme.textTheme.bodyMedium?.copyWith(color: c.error),
              ),
            ),
          ?errorAction,
        ],
      ),
    );
  }
}

class _EngineButton extends StatelessWidget {
  const _EngineButton({
    required this.label,
    required this.icon,
    required this.busy,
    required this.running,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool busy, running;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MaterialPress(
      enabled: !busy,
      scale: false,
      builder: (states, interaction) => SpringMotion(
        target: interaction.pressed
            ? 1
            : busy || running
            ? .64
            : 0,
        spring: AppMotion.pressSpring,
        builder: (radius, child) => AnimatedBuilder(
          animation: radius,
          child: child,
          builder: (context, child) {
            final t = radius.value.clamp(0.0, 1.0);
            return FilledButton.icon(
              key: const ValueKey('service-toggle'),
              statesController: states,
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 52),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                backgroundColor: running
                    ? colors.secondaryContainer
                    : colors.primary,
                foregroundColor: running
                    ? colors.onSecondaryContainer
                    : colors.onPrimary,
                disabledBackgroundColor: colors.surfaceContainerHighest,
                disabledForegroundColor: colors.onSurfaceVariant,
                animationDuration: Duration.zero,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadiusDirectional.horizontal(
                    start: Radius.circular(26 - 14 * t),
                    end: Radius.circular(20 - 8 * t),
                  ),
                ),
              ),
              onPressed: busy
                  ? null
                  : () {
                      AnimationUtils.mediumHaptic();
                      onPressed();
                    },
              icon: Icon(icon, size: 21),
              label: child!,
            );
          },
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    );
  }
}
