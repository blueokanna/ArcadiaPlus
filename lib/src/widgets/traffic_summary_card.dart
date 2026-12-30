import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../rust/types.dart';
import '../theme/app_shapes.dart';
import 'dashboard_surface.dart';

/// Current rates and engine-owned counters. The widget retains no samples.
class TrafficSummaryCard extends StatelessWidget {
  const TrafficSummaryCard({
    super.key,
    required this.stats,
    this.running = false,
  });

  final TrafficStats? stats;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final totals = stats;
    final down = _DirectionTile(
      label: l10n.download,
      totalLabel: l10n.total,
      total: totals?.download,
      rate: running ? totals?.downloadSpeed : null,
      down: true,
    );
    final up = _DirectionTile(
      label: l10n.upload,
      totalLabel: l10n.total,
      total: totals?.upload,
      rate: running ? totals?.uploadSpeed : null,
      down: false,
    );
    return DashboardSurface(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DashboardStyle.contentGap,
        children: [
          DashboardHeading(
            title: l10n.trafficStatistics,
            icon: Icons.swap_vert_rounded,
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final inline =
                  constraints.maxWidth >=
                  MediaQuery.textScalerOf(context).scale(252);
              if (!inline) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: DashboardStyle.gap,
                  children: [down, up],
                );
              }
              return Row(
                spacing: DashboardStyle.gap,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: down),
                  Expanded(child: up),
                ],
              );
            },
          ),
          Wrap(
            key: const ValueKey('traffic-route-totals'),
            spacing: 16,
            runSpacing: DashboardStyle.gap,
            children: [
              Tooltip(
                message: l10n.directTrafficHelp,
                child: _RouteTotal(
                  label: l10n.directTraffic,
                  value: totals == null
                      ? null
                      : totals.directUpload + totals.directDownload,
                ),
              ),
              _RouteTotal(
                label: l10n.proxyTraffic,
                value: totals == null
                    ? null
                    : totals.proxyUpload + totals.proxyDownload,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DirectionTile extends StatelessWidget {
  const _DirectionTile({
    required this.label,
    required this.totalLabel,
    required this.total,
    required this.rate,
    required this.down,
  });

  final String label, totalLabel;
  final BigInt? total, rate;
  final bool down;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final c = theme.colorScheme;
    final outer = AppShapes.large.topLeft;
    final inner = AppShapes.medium.topLeft;
    final formatted = _bytes(rate);
    final unitStart = formatted.indexOf(' ');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DashboardStyle.metricFill(c, download: down),
        borderRadius: BorderRadiusDirectional.only(
          topStart: down ? outer : inner,
          bottomStart: down ? outer : inner,
          topEnd: down ? inner : outer,
          bottomEnd: down ? inner : outer,
        ),
      ),
      child: Padding(
        padding: DashboardStyle.tilePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Row(
              spacing: 4,
              children: [
                Icon(
                  down ? Icons.south_rounded : Icons.north_rounded,
                  size: 19,
                  color: down ? c.primary : c.tertiary,
                ),
                Expanded(
                  child: Text(
                    label,
                    style: text.labelLarge?.copyWith(color: c.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            Text.rich(
              TextSpan(
                text: formatted.substring(0, unitStart),
                style: DashboardStyle.number(text.headlineSmall, c.onSurface),
                children: [
                  TextSpan(
                    text: '${formatted.substring(unitStart)}/s',
                    style: text.labelMedium?.copyWith(
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              '$totalLabel: ${_bytes(total)}',
              style: text.bodySmall?.copyWith(
                color: c.onSurfaceVariant,
                fontFeatures: DashboardStyle.figures,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteTotal extends StatelessWidget {
  const _RouteTotal({required this.label, required this.value});
  final String label;
  final BigInt? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
      child: Text.rich(
        TextSpan(
          text: '$label  ',
          style: theme.textTheme.bodySmall,
          children: [
            TextSpan(
              text: _bytes(value),
              style: DashboardStyle.number(
                theme.textTheme.labelMedium,
                theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _bytes(BigInt? bytes) {
  if (bytes == null || bytes == BigInt.zero) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}
