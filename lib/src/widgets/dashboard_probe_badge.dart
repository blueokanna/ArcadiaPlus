import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../services/dashboard_diagnostics.dart';
import '../theme/app_shapes.dart';

class DashboardProbeBadge extends StatelessWidget {
  const DashboardProbeBadge({super.key, required this.route});

  final DashboardProbeRoute? route;

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final proxied = route?.proxy == true;
    final label = route == null
        ? l10n.probePathUnavailable
        : proxied
        ? l10n.probeThroughProxy
        : l10n.directConnection;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: AppShapes.pill,
        color: proxied
            ? colors.secondaryContainer
            : colors.surfaceContainerHigh,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 5,
          children: [
            Icon(
              route == null
                  ? Icons.link_off_rounded
                  : proxied
                  ? Icons.alt_route_rounded
                  : Icons.public_rounded,
              size: 14,
              color: proxied
                  ? colors.onSecondaryContainer
                  : colors.onSurfaceVariant,
            ),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: proxied
                    ? colors.onSecondaryContainer
                    : colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
