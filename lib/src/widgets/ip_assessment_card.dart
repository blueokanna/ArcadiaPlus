import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../services/exit_ip_service.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';

String _percent(int? n) => n == null ? '—' : '$n%';

class RiskSummary extends StatelessWidget {
  const RiskSummary({super.key});

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final exit = context.watch<ExitIpController>();
    final details = exit.report?.assessment;
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final score = details?.overall;
    if (details == null) {
      return Row(
        spacing: 12,
        children: [
          Icon(Icons.shield_outlined, color: c.onSurfaceVariant),
          Expanded(
            child: Text(
              exit.loading
                  ? (zh ? '正在查询网络风险…' : 'Checking network risk…')
                  : (zh
                        ? '暂无多源风险评估'
                        : 'No multi-source risk assessment available'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }
    final label = switch (details.level?.toLowerCase()) {
      'low' => zh ? '低风险' : 'Low risk',
      'medium' || 'moderate' => zh ? '中风险' : 'Medium risk',
      'high' => zh ? '高风险' : 'High risk',
      'very_high' || 'critical' => zh ? '极高风险' : 'Very high risk',
      _ => details.level,
    };
    Widget metric(
      IconData icon,
      String name,
      String value,
      List<String> lines,
      Color color,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          spacing: 6,
          children: [
            Icon(icon, size: 18, color: color),
            Expanded(
              child: Text(
                name,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          value,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
        const SizedBox(height: 5),
        for (final line in lines)
          Text(
            line,
            style: theme.textTheme.bodySmall?.copyWith(
              color: c.onSurfaceVariant,
            ),
          ),
      ],
    );
    final risk = metric(
      Icons.shield_outlined,
      zh ? '综合风险' : 'Overall risk',
      score == null ? '—' : '$score / 100',
      [?label, '${zh ? '置信度' : 'Confidence'}  ${_percent(details.confidence)}'],
      const {
            'high',
            'very_high',
            'critical',
          }.contains(details.level?.toLowerCase())
          ? c.error
          : c.primary,
    );
    final usage = metric(
      Icons.hub_outlined,
      zh ? '网络用途共识' : 'Network usage consensus',
      details.consensus == null ? '—' : details.networkLabel!,
      [
        '${zh ? '一致率' : 'Agreement'}  ${_percent(details.agreement)}',
        '${zh ? '可用来源' : 'Available sources'}  ${details.sources ?? '—'}',
      ],
      c.tertiary,
    );
    return LayoutBuilder(
      builder: (context, size) {
        if (size.maxWidth < MediaQuery.textScalerOf(context).scale(308)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [risk, usage],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            Expanded(flex: 9, child: risk),
            Expanded(flex: 11, child: usage),
          ],
        );
      },
    );
  }
}

class IpAssessmentCard extends StatelessWidget {
  const IpAssessmentCard({super.key});

  @override
  Widget build(BuildContext context) {
    final exit = context.watch<ExitIpController>();
    final report = exit.report;
    final info = report?.assessment;
    final radar = report?.traffic;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final score = report?.riskScore;
    final pure = score == null ? null : 100 - score;
    final date = info?.updatedAt;
    final fields = <(String, String?)>[
      (zh ? '公网 IP' : 'Public IP', report?.ip),
      if (exit.ipv4 != null && exit.ipv4 != report) ('IPv4', exit.ipv4?.ip),
      if (exit.ipv6 != null && exit.ipv6 != report) ('IPv6', exit.ipv6?.ip),
      (zh ? '位置' : 'Location', info?.location ?? report?.countryCode),
      ('ASN', info?.asn),
      (zh ? 'ASN 所有者' : 'ASN owner', info?.owner),
      (zh ? '公司' : 'Company', info?.company ?? report?.organization),
      (zh ? 'IP 类型（单源）' : 'IP type (single source)', info?.ipType),
      (
        zh ? '原生 IP' : 'Native IP',
        switch (info?.native) {
          true => zh ? '是' : 'Yes',
          false => zh ? '否' : 'No',
          null => null,
        },
      ),
      (
        zh ? '单源风险评分' : 'Single-source risk score',
        _percent(info?.score ?? (info == null ? score : null)),
      ),
      (
        zh ? '经度 / 纬度' : 'Longitude / latitude',
        info?.longitude != null && info?.latitude != null
            ? '${info!.longitude!.toStringAsFixed(4)} / ${info.latitude!.toStringAsFixed(4)}'
            : null,
      ),
    ];
    return Card(
      elevation: 0,
      color: c.surfaceContainerLow,
      shape: const RoundedRectangleBorder(borderRadius: AppShapes.extraLarge),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.travel_explore_rounded, color: c.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    zh ? '出口 IP 质量' : 'IP reputation',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: zh ? '重新检测' : 'Check again',
                  onPressed: exit.canRefresh ? exit.refresh : null,
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (report == null) ...[
              if (exit.loading && AppMotion.enabled(context))
                const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text(
                exit.loading
                    ? (zh ? '正在查询公网地址…' : 'Looking up public IP…')
                    : (zh ? '暂时无法获取公网地址' : 'Public IP unavailable'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
            ] else ...[
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.secondaryContainer,
                  borderRadius: AppShapes.medium,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            _percent(pure),
                            style: theme.textTheme.headlineMedium?.copyWith(
                              color: c.onSecondaryContainer,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            zh ? '参考纯净度' : 'Estimated purity',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: c.onSecondaryContainer,
                            ),
                          ),
                        ],
                      ),
                      if (pure != null || exit.loading) ...[
                        const SizedBox(height: 8),
                        if (pure != null)
                          _MeasuredBar(
                            value: pure / 100,
                            track: c.surfaceContainerLow,
                          )
                        else if (AppMotion.enabled(context))
                          const LinearProgressIndicator(),
                      ],
                      const SizedBox(height: 8),
                      Text(
                        pure == null
                            ? (exit.loading
                                  ? (zh ? '正在检测出口' : 'Checking IP')
                                  : (zh ? '暂无风险评分' : 'No risk score available'))
                            : '${report.source} · 100 − ${info?.overall == null ? (zh ? '单源风险分' : 'single-source risk') : (zh ? '综合风险分' : 'overall risk')}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: c.onSecondaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                  final columns = (constraints.maxWidth / (160 * scale))
                      .floor()
                      .clamp(1, 3);
                  return Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final (name, value) in fields)
                        Container(
                          width:
                              (constraints.maxWidth - 6 * (columns - 1)) /
                              columns,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: c.surfaceContainer,
                            borderRadius: AppShapes.medium,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              Text(
                                name,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                value ?? '—',
                                style: theme.textTheme.titleSmall,
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              const Divider(height: 26),
              Text(
                '${zh ? 'ASN 流量' : 'ASN traffic'}${radar == null ? '' : ' · Cloudflare Radar ${radar.window}'}',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 10),
              if (radar != null)
                _MeasuredBar(value: radar.human / 100, track: c.tertiary),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 10,
                children: [
                  Text(
                    '${zh ? '人类' : 'Human'}  ${radar == null ? '—' : '${radar.human.toStringAsFixed(1)}%'}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.primary,
                    ),
                  ),
                  Text(
                    '${zh ? '机器' : 'Bot'}  ${radar == null ? '—' : '${radar.bot.toStringAsFixed(1)}%'}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: c.tertiary,
                    ),
                  ),
                ],
              ),
              if (date != null) ...[
                const SizedBox(height: 12),
                Text(
                  '${info!.partial ? (zh ? '部分快照' : 'Partial snapshot') : 'CheckIP'} · ${MaterialLocalizations.of(context).formatShortDate(date)} ${TimeOfDay.fromDateTime(date).format(context)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// Only the indicator interpolates. Its accessible value and the adjacent
/// numeric label always describe the latest completed observation.
class _MeasuredBar extends StatelessWidget {
  const _MeasuredBar({required this.value, required this.track});
  final double value;
  final Color track;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: value.clamp(0.0, 1.0)),
        duration: AppMotion.duration(context),
        curve: AppMotion.standardCurve,
        builder: (context, fraction, _) => LinearProgressIndicator(
          value: fraction,
          color: Theme.of(context).colorScheme.primary,
          backgroundColor: track,
          minHeight: 8,
          borderRadius: AppShapes.medium,
        ),
      ),
    ),
  );
}
