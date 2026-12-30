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
    final number = NumberFormat(
      '0.#',
      locale.toLanguageTag().replaceAll('-', '_'),
    );
    String mb(int bytes) => '${number.format(bytes / 1000000)} MB';
    const limit = AppMemoryPolicy.processBudgetBytes;
    return ValueListenableBuilder<ProcessMemory>(
      valueListenable: samples ?? AppMemoryPolicy.memory,
      builder: (context, memory, _) {
        final (residentBytes: rss, peakBytes: peak) = memory;
        final overBudget = peak != null && peak >= limit;
        final nearBudget = rss != null && rss >= limit * .9;
        final bg = overBudget ? c.errorContainer : c.surfaceContainerLow;
        final fg = overBudget ? c.onErrorContainer : c.onSurface;
        final subdued = overBudget ? c.onErrorContainer : c.onSurfaceVariant;
        return DecoratedBox(
          key: const ValueKey('process-memory'),
          decoration: BoxDecoration(color: bg, borderRadius: AppShapes.large),
          child: Padding(
            padding: DashboardStyle.tilePadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 5,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 3,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        Icon(Icons.memory_rounded, size: 17, color: subdued),
                        Flexible(
                          child: Text(
                            l10n.processRss,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: subdued,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      rss == null ? '—' : mb(rss),
                      style: DashboardStyle.number(
                        theme.textTheme.labelLarge,
                        fg,
                      ),
                      semanticsLabel: rss == null
                          ? l10n.memorySampleUnavailable
                          : null,
                    ),
                  ],
                ),
                if (rss != null)
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: (rss / limit).clamp(0, 1),
                      color: overBudget || nearBudget ? c.error : c.primary,
                      backgroundColor: overBudget
                          ? c.error.withValues(alpha: .18)
                          : c.outlineVariant,
                      minHeight: 4,
                      borderRadius: AppShapes.small,
                    ),
                  ),
                if (peak != null)
                  Text(
                    '${l10n.processPeak} ${mb(peak)} / ${mb(limit)}',
                    style: theme.textTheme.bodySmall?.copyWith(color: subdued),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
