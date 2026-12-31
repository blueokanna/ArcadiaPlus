import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:intl/intl.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_shapes.dart';
import '../utils/app_memory_policy.dart';
import 'dashboard_surface.dart';

class MemoryUsageTile extends StatelessWidget {
  const MemoryUsageTile({super.key, this.samples});
  final ValueListenable<ProcessMemory>? samples;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final l10n = AppLocalizations.of(context) ?? AppLocalizations(locale);
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final number = NumberFormat('0.#', locale.toString());
    const limit = AppMemoryPolicy.processBudgetBytes;

    Widget gauge(String title, IconData icon, int? bytes, Color color) {
      final value = bytes == null
          ? '—'
          : '${number.format(bytes / 1000000)} MB';
      return Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 5,
          children: [
            Row(
              spacing: 5,
              children: [
                Icon(icon, size: 17, color: color),
                Flexible(child: Text(title, style: theme.textTheme.labelLarge)),
              ],
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: DashboardStyle.number(
                  theme.textTheme.titleMedium,
                  c.onSurface,
                ),
                semanticsLabel: bytes == null
                    ? l10n.memorySampleUnavailable
                    : value,
              ),
            ),
            if (bytes == null)
              // Reserve the track during startup so the controls below the
              // card stay in place when the first native sample arrives.
              Container(
                height: 7,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(8),
                ),
              )
            else
              LinearProgressIndicator(
                value: (bytes / limit).clamp(0, 1),
                minHeight: 7,
                color: color,
                backgroundColor: color.withValues(alpha: .15),
                borderRadius: BorderRadius.circular(8),
                trackGap: 4,
                stopIndicatorColor: color,
                stopIndicatorRadius: 2,
                semanticsLabel: '$title · $value / 300 MB',
              ),
          ],
        ),
      );
    }

    return ValueListenableBuilder<ProcessMemory>(
      valueListenable: samples ?? AppMemoryPolicy.memory,
      builder: (context, memory, _) {
        final (:residentBytes, :coreBytes) = memory;
        // An allocation counter may exceed resident pages. Never manufacture
        // a negative reading or count all RSS as app memory during startup.
        final app =
            residentBytes != null &&
                coreBytes != null &&
                residentBytes >= coreBytes
            ? residentBytes - coreBytes
            : null;
        return DecoratedBox(
          key: const ValueKey('process-memory'),
          decoration: BoxDecoration(
            color: c.surfaceContainerLow,
            borderRadius: AppShapes.large,
          ),
          child: Padding(
            padding: DashboardStyle.tilePadding,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 16,
              children: [
                gauge(
                  l10n.coreMemory,
                  Icons.memory_rounded,
                  coreBytes,
                  c.primary,
                ),
                gauge(l10n.appMemory, Icons.widgets_rounded, app, c.tertiary),
              ],
            ),
          ),
        );
      },
    );
  }
}
