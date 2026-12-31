import 'dart:math' as math;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../providers/general_settings_provider.dart';
import '../services/dashboard_diagnostics.dart';
import '../services/exit_ip_service.dart';
import '../services/network_speed_test.dart';
import '../services/speed_test_endpoint.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import 'app_bottom_sheet.dart';
import 'dashboard_surface.dart';
import 'material_press.dart';
import 'spring_motion.dart';

class NetworkSpeedCard extends StatelessWidget {
  const NetworkSpeedCard({super.key, required this.diagnostics});
  final DashboardDiagnostics diagnostics;

  Future<void> _chooseServer(
    BuildContext context,
    AppLocalizations l10n,
    List<SpeedTestEndpoint> servers,
    String selected,
  ) async {
    final choices = [
      (SpeedTestEndpoint.automatic, 'LibreSpeed · ${l10n.auto}'),
      for (final server in servers) (server.id, server.name),
    ];
    final result = await showAppBottomSheet<({String? server})>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheet).height * .72,
        ),
        child: ListView.builder(
          key: const ValueKey('speed-server-choices'),
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          itemCount: choices.length + 2,
          itemBuilder: (context, index) {
            if (index == 0) {
              return Padding(
                padding: DashboardStyle.tilePadding,
                child: Text(
                  l10n.speedServer,
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
              );
            }
            if (index > choices.length) {
              return ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: Text(l10n.speedCustomServer),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.pop(sheet, (server: null)),
              );
            }
            final (id, name) = choices[index - 1];
            return ListTile(
              shape: AppShapes.card,
              selected: id == selected,
              selectedTileColor: Theme.of(sheet).colorScheme.secondaryContainer,
              leading: Icon(
                index == 1 ? Icons.auto_awesome_rounded : Icons.dns_outlined,
              ),
              title: Text(name),
              trailing: id == selected
                  ? const Icon(Icons.check_circle_rounded)
                  : null,
              onTap: () => Navigator.pop(sheet, (server: id)),
            );
          },
        ),
      ),
    );
    if (!context.mounted || result == null) return;
    if (result.server case final id?) {
      diagnostics.selectSpeedServer(id);
    } else {
      context.push('/advanced-config');
    }
  }

  // The native proxy list may take several seconds. Don't retain the page
  // and its element tree while waiting for the reply.
  static Future<String?> Function(List<String>) _proxyPicker(
    WeakReference<BuildContext> owner,
    AppLocalizations l10n,
    String? selected,
  ) =>
      (tags) => _chooseProxy(owner.target, l10n, tags, selected);

  static Future<String?> _chooseProxy(
    BuildContext? context,
    AppLocalizations l10n,
    List<String> tags,
    String? selected,
  ) async {
    if (context == null || !context.mounted) return null;
    var filtered = tags;
    return showAppBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: StatefulBuilder(
          builder: (context, update) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: DashboardStyle.sectionPadding,
                child: TextField(
                  decoration: InputDecoration(
                    labelText: l10n.searchNodes,
                    prefixIcon: const Icon(Icons.search_rounded),
                  ),
                  onChanged: (value) {
                    final term = value.trim().toLowerCase();
                    update(
                      () => filtered = term.isEmpty
                          ? tags
                          : tags
                                .where(
                                  (tag) => tag.toLowerCase().contains(term),
                                )
                                .toList(growable: false),
                    );
                  },
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final tag = filtered[index];
                    return ListTile(
                      selected: tag == selected,
                      leading: const Icon(Icons.alt_route_rounded),
                      title: Text(tag),
                      trailing: const Icon(Icons.play_arrow_rounded),
                      onTap: () => Navigator.pop(context, tag),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<SpeedTestEndpoint> _candidates(String? country) {
    final near = switch (country) {
      'CN' || 'HK' || 'TW' || 'KR' => 'JP',
      'RU' => 'CZ',
      _ => country,
    };
    final nodes = SpeedTestEndpoint.public;
    return [
      ...nodes.where((s) => s.supportsUpload && s.country == near),
      ...nodes.where((s) => s.supportsUpload && s.country != near),
      ...nodes.where((s) => !s.supportsUpload && s.country == country),
      ...nodes.where((s) => !s.supportsUpload && s.country != country),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final custom = SpeedTestEndpoint.savedCustomServer(
      context.select<GeneralSettingsProvider?, String>(
        (model) => model?.networkSpeedServer ?? '',
      ),
    );
    final country =
        context.select<ExitIpController?, String?>(
          (exit) => exit?.report?.countryCode,
        ) ??
        Localizations.localeOf(context).countryCode ??
        (l10n.locale.languageCode == 'ru' ? 'RU' : null);
    final nodes = [?custom, ...SpeedTestEndpoint.public];
    return ListenableBuilder(
      listenable: diagnostics,
      builder: (context, _) {
        final selection =
            diagnostics.speedServerChoice ??
            custom?.id ??
            SpeedTestEndpoint.automatic;
        final selected = nodes
            .where((node) => node.id == selection)
            .firstOrNull;
        final testing = diagnostics.measuring;
        final enabled = diagnostics.canMeasureCurrent;
        final direct = diagnostics.reading(SpeedPath.direct);
        final proxy = diagnostics.reading(SpeedPath.proxy);
        final active = diagnostics.activePath;
        Widget action(
          SpeedPath path,
          String label,
          IconData icon,
          VoidCallback? start,
        ) {
          final running = active == path;
          return _SpeedAction(
            key: ValueKey(path),
            label: running ? l10n.stopDiagnostics : label,
            hint: running
                ? l10n.stopDiagnostics
                : path == SpeedPath.current
                ? l10n.speedPayloadBudget
                : '$label · Cloudflare · 10 MiB',
            testing: running,
            icon: icon,
            secondary: path == SpeedPath.proxy,
            onPressed: running
                ? diagnostics.cancel
                : testing
                ? null
                : start,
          );
        }

        return DashboardSurface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: DashboardStyle.contentGap,
            children: [
              DashboardHeading(
                title: l10n.networkSpeedTest,
                icon: Icons.speed_rounded,
              ),
              LayoutBuilder(
                builder: (context, constraints) {
                  final buttons = [
                    action(
                      SpeedPath.direct,
                      l10n.speedDirect,
                      Icons.public_rounded,
                      diagnostics.canMeasureDirect
                          ? diagnostics.measureDirect
                          : null,
                    ),
                    action(
                      SpeedPath.proxy,
                      l10n.speedProxy,
                      Icons.alt_route_rounded,
                      diagnostics.canMeasureProxy
                          ? () => diagnostics.measureProxy(
                              _proxyPicker(
                                WeakReference(context),
                                l10n,
                                proxy.tag,
                              ),
                            )
                          : null,
                    ),
                  ];
                  if (constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(278)) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: DashboardStyle.gap,
                      children: buttons,
                    );
                  }
                  return Row(
                    spacing: DashboardStyle.gap,
                    children: [
                      for (final button in buttons) Expanded(child: button),
                    ],
                  );
                },
              ),
              if (direct.phase == SpeedTestPhase.idle &&
                  proxy.phase == SpeedTestPhase.idle)
                _SpeedResults(reading: direct, l10n: l10n)
              else ...[
                if (direct.phase != SpeedTestPhase.idle)
                  _SpeedResults(
                    reading: direct,
                    label: l10n.directConnection,
                    l10n: l10n,
                  ),
                if (proxy.phase != SpeedTestPhase.idle)
                  _SpeedResults(
                    reading: proxy,
                    label: l10n.proxyConnection,
                    l10n: l10n,
                  ),
              ],
              if (diagnostics.route != null) ...[
                const Divider(height: 1),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Tooltip(
                      message: l10n.speedServer,
                      child: InkWell(
                        borderRadius: AppShapes.large,
                        onTap: testing
                            ? null
                            : () => _chooseServer(
                                context,
                                l10n,
                                nodes,
                                selected?.id ?? SpeedTestEndpoint.automatic,
                              ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 6,
                            children: [
                              const Icon(Icons.dns_outlined, size: 20),
                              Flexible(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      l10n.speedCurrent,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                    ),
                                    Text(
                                      selected?.name ??
                                          'LibreSpeed · ${l10n.auto}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const Icon(Icons.expand_more_rounded, size: 19),
                            ],
                          ),
                        ),
                      ),
                    ),
                    action(
                      SpeedPath.current,
                      l10n.startNetworkSpeedTest,
                      Icons.play_arrow_rounded,
                      enabled
                          ? () => diagnostics.measureSpeed(
                              selected == null
                                  ? _candidates(country)
                                  : [selected],
                            )
                          : null,
                    ),
                  ],
                ),
                if (diagnostics.reading(SpeedPath.current).phase !=
                    SpeedTestPhase.idle)
                  ListenableBuilder(
                    listenable: diagnostics.speedProgress,
                    builder: (context, _) {
                      final reading = diagnostics.reading(SpeedPath.current);
                      if (reading.server?.id == SpeedTestEndpoint.custom &&
                          reading.server?.url != custom?.url) {
                        return const SizedBox.shrink();
                      }
                      return _SpeedResults(
                        reading: reading,
                        l10n: l10n,
                        pendingServer: selected?.name ?? 'LibreSpeed',
                      );
                    },
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SpeedResults extends StatelessWidget {
  const _SpeedResults({
    required this.reading,
    required this.l10n,
    this.label,
    this.pendingServer = 'Cloudflare',
  });
  final SpeedTestReading reading;
  final AppLocalizations l10n;
  final String? label;
  final String pendingServer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final status = switch (reading.phase) {
      SpeedTestPhase.idle || SpeedTestPhase.measuring => null,
      SpeedTestPhase.complete =>
        reading.identity == null ? l10n.exitUnavailable : null,
      SpeedTestPhase.connecting => l10n.speedSelecting,
      SpeedTestPhase.downloading => l10n.speedDownloading,
      SpeedTestPhase.uploading => l10n.speedUploading,
      SpeedTestPhase.identifying => l10n.speedIdentifying,
      SpeedTestPhase.unavailable => l10n.speedUnavailable,
      SpeedTestPhase.memoryLimit => l10n.speedMemoryLimit,
      SpeedTestPhase.cancelled => l10n.speedCancelled,
    };
    final server = reading.server;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: DashboardStyle.gap,
      children: [
        if (label != null)
          Text(
            [label, ?reading.tag].join(' · '),
            style: theme.textTheme.titleSmall,
          ),
        if (reading.phase == SpeedTestPhase.measuring)
          LinearProgressIndicator(semanticsLabel: l10n.networkSpeedTest),
        if (status == null || reading.downloadMbps != null)
          LayoutBuilder(
            builder: (context, constraints) {
              final down = _SpeedMetric(
                label: l10n.download,
                icon: Icons.south_rounded,
                value: reading.downloadMbps,
                download: true,
                locale: l10n.locale.toString(),
              );
              final up = _SpeedMetric(
                label: l10n.upload,
                icon: Icons.north_rounded,
                value: reading.uploadMbps,
                download: false,
                locale: l10n.locale.toString(),
              );
              if (constraints.maxWidth <
                  MediaQuery.textScalerOf(context).scale(250)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: DashboardStyle.gap,
                  children: [down, up],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: DashboardStyle.gap,
                children: [
                  Expanded(child: down),
                  Expanded(child: up),
                ],
              );
            },
          ),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                text: '${l10n.speedLatency}  ',
                children: [
                  TextSpan(
                    text: _latency(reading.latency),
                    style: DashboardStyle.number(
                      theme.textTheme.labelMedium,
                      colors.onSurface,
                    ),
                  ),
                ],
              ),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            Text(
              '${l10n.speedServer} · ${server?.name ?? reading.site ?? pendingServer}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (server?.supportsUpload == false)
              Text(l10n.speedDownloadOnly, style: theme.textTheme.labelMedium),
            if (reading.phase == SpeedTestPhase.complete &&
                server?.supportsUpload == true &&
                reading.uploadMbps == null)
              Text(
                l10n.speedUploadUnavailable,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
          ],
        ),
        if (status != null)
          Semantics(
            liveRegion: true,
            child: Text(
              status,
              style: theme.textTheme.bodySmall?.copyWith(
                color: reading.phase == SpeedTestPhase.unavailable
                    ? colors.error
                    : colors.onSurfaceVariant,
              ),
            ),
          ),
        if (reading.identity case final identity?)
          _SpeedIdentity(identity: identity, l10n: l10n),
      ],
    );
  }

  static String _latency(Duration? delay) => switch (delay?.inMilliseconds) {
    null => '—',
    0 => '<1 ms',
    final ms => '$ms ms',
  };
}

class _SpeedAction extends StatelessWidget {
  const _SpeedAction({
    super.key,
    required this.icon,
    required this.secondary,
    required this.label,
    required this.hint,
    required this.testing,
    this.onPressed,
  });

  final String label, hint;
  final IconData icon;
  final bool secondary;
  final bool testing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: hint,
    child: MaterialPress(
      enabled: onPressed != null,
      scale: false,
      builder: (states, interaction) => SpringMotion(
        target: interaction.pressed
            ? 1
            : testing
            ? .65
            : 0,
        spring: AppMotion.pressSpring,
        builder: (position, child) => AnimatedBuilder(
          animation: position,
          child: child,
          builder: (context, text) => FilledButton.icon(
            statesController: states,
            onPressed: onPressed,
            icon: Icon(testing ? Icons.stop_rounded : icon, size: 21),
            label: text!,
            style: FilledButton.styleFrom(
              backgroundColor: testing
                  ? Theme.of(context).colorScheme.error
                  : secondary
                  ? Theme.of(context).colorScheme.secondaryContainer
                  : null,
              foregroundColor: testing
                  ? Theme.of(context).colorScheme.onError
                  : secondary
                  ? Theme.of(context).colorScheme.onSecondaryContainer
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              minimumSize: const Size(48, 48),
              animationDuration: Duration.zero,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  24 - 12 * position.value.clamp(0.0, 1.0),
                ),
              ),
            ),
          ),
        ),
        child: Text(label, textAlign: TextAlign.center),
      ),
    ),
  );
}

class _SpeedMetric extends StatelessWidget {
  const _SpeedMetric({
    required this.label,
    required this.icon,
    required this.value,
    required this.download,
    required this.locale,
  });

  final String label, locale;
  final IconData icon;
  final double? value;
  final bool download;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ink = colors.onSurface;
    final accent = download ? colors.primary : colors.tertiary;
    final rate = value;
    final (number, unit) = switch (rate) {
      null => (null, 'Mbps'),
      >= 1000 => (rate / 1000, 'Gbps'),
      < 1 => (rate * 1000, 'kbps'),
      _ => (rate, 'Mbps'),
    };
    final numberLabel = number == null
        ? '—'
        : NumberFormat.decimalPatternDigits(
            locale: locale,
            decimalDigits: number < 10 ? 2 : 1,
          ).format(number);
    const large = Radius.circular(22);
    const small = Radius.circular(13);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: DashboardStyle.metricFill(colors, download: download),
        borderRadius: BorderRadiusDirectional.only(
          topStart: download ? large : small,
          bottomStart: download ? large : small,
          topEnd: download ? small : large,
          bottomEnd: download ? small : large,
        ),
      ),
      child: Padding(
        padding: DashboardStyle.tilePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 7,
          children: [
            Wrap(
              spacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(icon, size: 19, color: accent),
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(color: ink),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 6,
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      text: numberLabel,
                      style: DashboardStyle.number(
                        theme.textTheme.headlineSmall,
                        ink,
                      ),
                      children: [
                        TextSpan(
                          text: ' $unit',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ExcludeSemantics(
                  child: SpringMotion(
                    target: rate == null
                        ? 0
                        : 1 - math.exp(-math.sqrt(rate) / 10),
                    child: const SizedBox(width: 32, height: 24),
                    builder: (motion, child) => RepaintBoundary(
                      child: CustomPaint(
                        painter: _SpeedDial(motion, accent),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SpeedDial extends CustomPainter {
  _SpeedDial(this.progress, this.color) : super(repaint: progress);

  final Animation<double> progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final dial = Rect.fromCircle(
      center: Offset(size.width / 2, size.height - 8),
      radius: 12,
    );
    final track = Paint()
      ..color = color.withValues(alpha: .24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;
    const start = math.pi * .86;
    const sweep = math.pi * 1.28;
    canvas.drawArc(dial, start, sweep, false, track);
    final amount = progress.value.clamp(0.0, 1.0);
    if (amount > 0) {
      canvas.drawArc(dial, start, sweep * amount, false, track..color = color);
    }
    canvas.drawCircle(dial.center, 2.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SpeedDial oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

class _SpeedIdentity extends StatelessWidget {
  const _SpeedIdentity({required this.identity, required this.l10n});
  final SpeedTestIdentity identity;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final report = identity.report;
    final theme = Theme.of(context);
    final color = theme.colorScheme;
    final details = {
      ?report.organization,
      ?report.location,
      report.source,
    }.join(' · ');
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: color.surfaceContainerLow,
        shape: AppShapes.largeControl,
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(
          start: 12,
          end: 4,
          top: 8,
          bottom: 8,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    identity.sameServer
                        ? l10n.speedObservedExit
                        : l10n.speedLookupExit,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: color.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    report.ip,
                    textDirection: TextDirection.ltr,
                    style: DashboardStyle.number(
                      theme.textTheme.titleMedium,
                      color.onSurface,
                    ),
                  ),
                  Text(
                    details,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: color.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: l10n.copy,
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: report.ip)),
              icon: const Icon(Icons.content_copy_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}
