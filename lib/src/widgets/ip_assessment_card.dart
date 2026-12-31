import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/checkip.dart' show AsnTraffic;
import '../services/exit_ip_service.dart';
import '../theme/app_shapes.dart';
import 'dashboard_surface.dart';
import 'exit_globe.dart';
import 'region_flag.dart';

class IpAssessmentCard extends StatelessWidget {
  const IpAssessmentCard({super.key});

  @override
  Widget build(BuildContext context) {
    final exit = context.watch<ExitIpController>();
    final report = exit.report;
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return DashboardSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: DashboardStyle.gap,
        children: [
          DashboardHeading(
            title: l10n.dashboardExit,
            icon: Icons.public_rounded,
            action: IconButton(
              tooltip: l10n.exitRefresh,
              onPressed: exit.canRefresh ? exit.refresh : null,
              icon: Icon(
                exit.loading
                    ? Icons.hourglass_top_rounded
                    : Icons.refresh_rounded,
              ),
            ),
          ),
          if (report == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  exit.loading ? l10n.exitChecking : l10n.exitUnavailable,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
            )
          else
            _ExitReportContent(
              report: report,
              alternate: identical(report, exit.ipv4) ? exit.ipv6 : exit.ipv4,
              l10n: l10n,
            ),
        ],
      ),
    );
  }
}

class _ExitReportContent extends StatelessWidget {
  const _ExitReportContent({
    required this.report,
    required this.alternate,
    required this.l10n,
  });
  final ExitIpReport report;
  final ExitIpReport? alternate;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final info = report.assessment;
    final radar = report.traffic;
    final location = report.location ?? report.countryCode;
    final network = _networkLabel(report, l10n);
    final caption = [?location, ?network].join(' · ');
    final identity = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        _ExitAddress(ip: report.ip, prominent: true, copy: l10n.copy),
        if (caption.isNotEmpty)
          Row(
            spacing: 5,
            children: [
              if (report.countryCode != null)
                RegionFlag(
                  countryCode: report.countryCode,
                  fallback: const SizedBox.shrink(),
                ),
              Flexible(
                child: Text(
                  caption,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        _RiskBadge(report: report, l10n: l10n),
      ],
    );
    final organization = {
      for (final value in [?info?.owner, ?info?.company, ?report.organization])
        value.toLowerCase(): value,
    }.values.join(' · ');
    final facts = <(String, String)>[
      if (info?.asn case final asn?) ('ASN', asn),
      if (organization.isNotEmpty) (l10n.exitProvider, organization),
      if (info?.confidence case final confidence?)
        (l10n.exitConfidence, '$confidence%'),
      if (info?.agreement case final agreement?)
        (l10n.exitAgreement, '$agreement%'),
      if (info?.sources case final sources?) (l10n.exitSources, sources),
      if (info?.native case final native?)
        (l10n.exitNativeIp, native ? l10n.yes : l10n.no),
    ];
    final when = info?.updatedAt ?? report.checkedAt;
    final date = MaterialLocalizations.of(context).formatShortDate(when);
    final time = TimeOfDay.fromDateTime(when).format(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: DashboardStyle.contentGap,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            // Reserve the address and copy target before sizing the globe.
            final available =
                constraints.maxWidth -
                DashboardStyle.contentGap -
                _ExitAddress.minimumRowWidth(context);
            if (available < 64) return identity;
            final preferred = (constraints.maxWidth * .29).clamp(88.0, 144.0);
            final diameter = preferred.clamp(64.0, available);
            return Row(
              spacing: DashboardStyle.contentGap,
              children: [
                Expanded(child: identity),
                SizedBox.square(
                  dimension: diameter,
                  child: ExitGlobe(
                    coordinates: report.coordinates,
                    interactive: true,
                  ),
                ),
              ],
            );
          },
        ),
        if (alternate case final address?)
          _ExitAddress(ip: address.ip, prominent: false, copy: l10n.copy),
        if (facts.isNotEmpty)
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: AppShapes.large,
            ),
            child: Padding(
              padding: DashboardStyle.tilePadding,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final minWidth = MediaQuery.textScalerOf(context).scale(132);
                  final columns = (constraints.maxWidth / minWidth)
                      .floor()
                      .clamp(1, 3);
                  final width =
                      (constraints.maxWidth -
                          (columns - 1) * DashboardStyle.contentGap) /
                      columns;
                  return Wrap(
                    spacing: DashboardStyle.contentGap,
                    runSpacing: DashboardStyle.gap,
                    children: [
                      for (final (label, value) in facts)
                        SizedBox(
                          width: width,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 2,
                            children: [
                              Text(
                                label,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                              Text(value, style: theme.textTheme.bodyMedium),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        if (radar != null) _RadarSummary(traffic: radar, l10n: l10n),
        Wrap(
          spacing: DashboardStyle.gap,
          runSpacing: 4,
          children: [
            Text(report.source, style: theme.textTheme.labelMedium),
            Text(
              '$date $time',
              style: theme.textTheme.bodySmall?.copyWith(
                color: c.onSurfaceVariant,
              ),
            ),
            if (info?.partial == true)
              Text(
                l10n.exitPartial,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ExitAddress extends StatelessWidget {
  const _ExitAddress({
    required this.ip,
    required this.prominent,
    required this.copy,
  });
  final String ip, copy;
  final bool prominent;
  static const _copyGap = 4.0;

  static double _minimumTitleWidth(BuildContext context) {
    final body = Theme.of(context).textTheme.bodyLarge?.fontSize ?? 17;
    return MediaQuery.textScalerOf(context).scale(body) * 9;
  }

  static double minimumRowWidth(BuildContext context) =>
      _minimumTitleWidth(context) + _copyGap + kMinInteractiveDimension;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final ipv6 = ip.contains(':');
    final family = ipv6 ? 'IPv6' : 'IPv4';
    final largeAddress = prominent && !ipv6;
    final style = DashboardStyle.number(
      largeAddress ? theme.textTheme.titleLarge : theme.textTheme.bodyMedium,
      c.onSurface,
    );
    final address = Text(ip, textDirection: TextDirection.ltr, style: style);
    final row = Row(
      mainAxisSize: prominent ? MainAxisSize.min : MainAxisSize.max,
      spacing: _copyGap,
      children: [
        Flexible(
          fit: prominent ? FlexFit.loose : FlexFit.tight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                family,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: c.onSurfaceVariant,
                ),
              ),
              if (largeAddress)
                LayoutBuilder(
                  builder: (context, constraints) {
                    // Allow the title to fit beside the globe at normal sizes.
                    // At large text scales, break between whole octets instead.
                    if (constraints.maxWidth < _minimumTitleWidth(context)) {
                      return Text(
                        ip.replaceAll('.', '.\u200b'),
                        semanticsLabel: ip,
                        textDirection: TextDirection.ltr,
                        style: style,
                      );
                    }
                    return FittedBox(fit: BoxFit.scaleDown, child: address);
                  },
                )
              else
                address,
            ],
          ),
        ),
        IconButton(
          tooltip: '$copy $family',
          onPressed: () => Clipboard.setData(ClipboardData(text: ip)),
          icon: const Icon(Icons.content_copy_rounded, size: 17),
        ),
      ],
    );
    return prominent
        ? row
        : DecoratedBox(
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: AppShapes.large,
            ),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
              child: row,
            ),
          );
  }
}

class _RiskBadge extends StatelessWidget {
  const _RiskBadge({required this.report, required this.l10n});
  final ExitIpReport report;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final score = report.riskScore;
    final details = report.assessment;
    final level = details?.level?.toLowerCase();
    final severe =
        level == 'high' || level == 'very_high' || level == 'critical';
    final fg = severe ? c.onErrorContainer : c.onSecondaryContainer;
    final label = score == null
        ? l10n.exitUnrated
        : details?.overall != null
        ? l10n.exitOverallRisk
        : l10n.exitSingleRisk;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: severe ? c.errorContainer : c.secondaryContainer,
        shape: AppShapes.control,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Text.rich(
          TextSpan(
            text: label,
            children: [
              if (score != null)
                TextSpan(
                  text: '  $score/100',
                  style: DashboardStyle.number(theme.textTheme.labelMedium, fg),
                ),
            ],
          ),
          style: theme.textTheme.labelMedium?.copyWith(color: fg),
        ),
      ),
    );
  }
}

class _RadarSummary extends StatelessWidget {
  const _RadarSummary({required this.traffic, required this.l10n});
  final AsnTraffic traffic;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(
          '${l10n.exitAsnTraffic} · Cloudflare Radar${traffic.window.isEmpty ? '' : ' · ${traffic.window}'}',
          style: theme.textTheme.labelMedium?.copyWith(
            color: c.onSurfaceVariant,
          ),
        ),
        ExcludeSemantics(
          child: LinearProgressIndicator(
            value: traffic.human / 100,
            color: c.primary,
            backgroundColor: c.surfaceContainerHighest,
            borderRadius: AppShapes.small,
            minHeight: 4,
          ),
        ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              '${l10n.exitHuman} ${traffic.human.toStringAsFixed(1)}%',
              style: theme.textTheme.bodySmall,
            ),
            Text(
              '${l10n.exitBot} ${traffic.bot.toStringAsFixed(1)}%',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ],
    );
  }
}

String? _networkLabel(ExitIpReport report, AppLocalizations l10n) =>
    switch (report.network) {
      IpNetworkKind.residentialCandidate => l10n.exitResidential,
      IpNetworkKind.mobile => l10n.exitMobile,
      IpNetworkKind.hosting => l10n.exitHosting,
      IpNetworkKind.proxy => l10n.exitProxy,
      IpNetworkKind.unknown => report.assessment?.networkLabel,
    };
