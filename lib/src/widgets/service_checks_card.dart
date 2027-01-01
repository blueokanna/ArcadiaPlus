import 'dart:math' as math;

import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../services/dashboard_diagnostics.dart';
import '../services/ip_probe_client.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import 'dashboard_probe_badge.dart';
import 'dashboard_surface.dart';
import 'page_menu.dart';

class ServiceChecksCard extends StatefulWidget {
  const ServiceChecksCard({super.key, required this.diagnostics});

  final DashboardDiagnostics diagnostics;

  @override
  State<ServiceChecksCard> createState() => _ServiceChecksCardState();
}

class _ServiceChecksCardState extends State<ServiceChecksCard> {
  static const _groupKey = 'dashboard-service-group';
  DashboardServiceGroup? _group;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final stored = PageStorage.maybeOf(context)
        ?.readState(context, identifier: _groupKey);
    _group ??= stored is DashboardServiceGroup
        ? stored
        : DashboardServiceGroup.essentials;
  }

  void _selectGroup(DashboardServiceGroup group) {
    if (_group == group) return;
    setState(() => _group = group);
    PageStorage.maybeOf(context)
        ?.writeState(context, group, identifier: _groupKey);
  }

  @override
  Widget build(BuildContext context) {
    final diagnostics = widget.diagnostics;
    final group = _group!;
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    return DashboardSurface(
      child: ListenableBuilder(
        listenable: diagnostics,
        builder: (context, _) {
          final enabled = diagnostics.ready && !diagnostics.measuring;
          final checking = diagnostics.checking;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              DashboardHeading(
                title: l10n.serviceStatus,
                icon: Icons.monitor_heart_outlined,
                action: IconButton.filledTonal(
                  tooltip: checking ? l10n.stopDiagnostics : l10n.latencyTest,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(48),
                  ),
                  onPressed: !enabled
                      ? null
                      : checking
                      ? diagnostics.cancel
                      : () => diagnostics.checkServiceGroup(group),
                  icon: Icon(
                    checking ? Icons.stop_rounded : Icons.network_ping_rounded,
                    size: 21,
                  ),
                ),
              ),
              Wrap(
                spacing: DashboardStyle.gap,
                runSpacing: DashboardStyle.gap,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DashboardProbeBadge(route: diagnostics.route),
                  PageMenu(
                    items: [
                      for (final entry in DashboardServiceGroup.values)
                        MenuItemButton(
                          leadingIcon: Icon(
                            entry == group ? Icons.check_rounded : entry.icon,
                          ),
                          onPressed: () => _selectGroup(entry),
                          child: Text(entry.label(l10n)),
                        ),
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.network_ping_rounded),
                        onPressed: enabled && !checking
                            ? diagnostics.checkServices
                            : null,
                        child: Text(l10n.serviceProbeAll),
                      ),
                    ],
                    builder: (context, toggle, open) => TextButton.icon(
                      onPressed: toggle,
                      iconAlignment: IconAlignment.end,
                      icon: Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        size: 18,
                      ),
                      label: Text(group.label(l10n)),
                    ),
                  ),
                ],
              ),
              if (diagnostics.serviceMemoryLimited)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.serviceProbeMemoryLimit,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              LayoutBuilder(
                builder: (context, constraints) {
                  const gap = DashboardStyle.gap;
                  final minTile = math.max(
                    58.0,
                    MediaQuery.textScalerOf(context).scale(13) * 4.5,
                  );
                  final columns = [8, 4, 2, 1].firstWhere(
                    (count) =>
                        count == 1 ||
                        constraints.maxWidth >=
                            count *
                                    (count == 8
                                        ? math.max(84.0, minTile)
                                        : minTile) +
                                (count - 1) * gap,
                  );
                  final services = group.services;
                  return Column(
                    spacing: gap,
                    children: [
                      for (var row = 0; row < services.length; row += columns)
                        Row(
                          spacing: gap,
                          children: [
                            for (final service
                                in services.skip(row).take(columns))
                              Expanded(
                                key: ValueKey(service),
                                child: ListenableBuilder(
                                  listenable: diagnostics.serviceUpdates(
                                    service,
                                  ),
                                  builder: (context, _) => _ServiceTile(
                                    service: service,
                                    sample: diagnostics.observation(service),
                                    pending: diagnostics.isChecking(service),
                                    onPressed: enabled && !checking
                                        ? () =>
                                              diagnostics.checkServices(service)
                                        : null,
                                    l10n: l10n,
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

extension on DashboardServiceGroup {
  String label(AppLocalizations l10n) => switch (this) {
    DashboardServiceGroup.essentials => l10n.serviceGroupEssentials,
    DashboardServiceGroup.media => l10n.serviceGroupMedia,
    DashboardServiceGroup.social => l10n.serviceGroupSocial,
    DashboardServiceGroup.web => l10n.serviceGroupWeb,
  };

  IconData get icon => switch (this) {
    DashboardServiceGroup.essentials => Icons.apps_rounded,
    DashboardServiceGroup.media => Icons.play_circle_outline_rounded,
    DashboardServiceGroup.social => Icons.forum_outlined,
    DashboardServiceGroup.web => Icons.public_rounded,
  };
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.service,
    required this.sample,
    required this.pending,
    required this.onPressed,
    required this.l10n,
  });

  final DashboardService service;
  final HttpProbeObservation? sample;
  final bool pending;
  final VoidCallback? onPressed;
  final AppLocalizations l10n;

  static const _pressedShape = RoundedRectangleBorder(
    borderRadius: BorderRadiusDirectional.only(
      topStart: Radius.circular(10),
      bottomEnd: Radius.circular(10),
      topEnd: Radius.circular(15),
      bottomStart: Radius.circular(15),
    ),
  );
  static final _shape = WidgetStateProperty.resolveWith<OutlinedBorder>(
    (states) => states.contains(WidgetState.pressed)
        ? _pressedShape
        : AppShapes.largeControl,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final result = sample;
    final status = result?.status;
    final ms = result?.elapsed.inMilliseconds ?? 0;
    final delay = ms < 1 ? '<1 ms' : '$ms ms';
    final (visible, detail) = switch (result) {
      _ when pending => ('…', l10n.serviceProbeChecking),
      null => ('—', l10n.serviceProbeUntested),
      (status: final int code, elapsed: _, timedOut: _) => (
        delay,
        '$delay · HTTP $code',
      ),
      (status: null, elapsed: _, timedOut: true) => ('—', l10n.probeTimedOut),
      _ => ('—', l10n.probeUnreachable),
    };
    final (fill, ink) = switch (status) {
      _ when pending => (
        colors.secondaryContainer,
        colors.onSecondaryContainer,
      ),
      null when result == null => (
        colors.surfaceContainerHigh,
        colors.onSurfaceVariant,
      ),
      final int code when code >= 200 && code < 400 => (
        colors.primaryContainer,
        colors.onPrimaryContainer,
      ),
      _ => (colors.errorContainer, colors.onErrorContainer),
    };
    return Tooltip(
      message: '${service.label} · $detail',
      excludeFromSemantics: true,
      child: TextButton(
        style: TextButton.styleFrom(
          animationDuration: AppMotion.duration(context, AppMotion.short),
          minimumSize: const Size(48, 60),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
          backgroundColor: fill,
          disabledBackgroundColor: fill,
          foregroundColor: ink,
          disabledForegroundColor: ink,
        ).copyWith(shape: _shape),
        onPressed: onPressed,
        child: Semantics(
          label: service.label,
          value: detail,
          excludeSemantics: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: 3,
            children: [
              _ServiceMark(service: service),
              Text(
                visible,
                textAlign: TextAlign.center,
                style: DashboardStyle.number(theme.textTheme.labelMedium, ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ServiceMark extends StatelessWidget {
  const _ServiceMark({required this.service});

  final DashboardService service;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final highContrast = MediaQuery.highContrastOf(context);
    final dark = colors.brightness == Brightness.dark;
    final size = service == DashboardService.disneyPlus ? 28.0 : 24.0;
    final name = service == DashboardService.disneyPlus
        ? 'disney'
        : service.name;
    final tint = switch (service) {
      DashboardService.google || DashboardService.muse => null,
      _ when highContrast => colors.onSurface,
      DashboardService.youtube || DashboardService.netflix =>
        dark ? const Color(0xffff8790) : const Color(0xffb71025),
      DashboardService.spotify ||
      DashboardService.whatsapp ||
      DashboardService.disneyPlus =>
        dark ? const Color(0xff68dec1) : const Color(0xff006b58),
      DashboardService.claude ||
      DashboardService.reddit ||
      DashboardService.cloudflare ||
      DashboardService.gitlab ||
      DashboardService.stackOverflow =>
        dark ? const Color(0xffffb18d) : const Color(0xff99421d),
      DashboardService.primeVideo ||
      DashboardService.bilibili ||
      DashboardService.telegram ||
      DashboardService.signal ||
      DashboardService.bluesky =>
        dark ? const Color(0xff87ccff) : const Color(0xff005d9b),
      DashboardService.gemini ||
      DashboardService.twitch ||
      DashboardService.discord ||
      DashboardService.instagram => colors.tertiary,
      _ => colors.onSurface,
    };
    return SizedBox.square(
      dimension: 28,
      child: Center(
        child: Image.asset(
          'assets/service_marks/$name.png',
          width: size,
          height: size,
          cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
              .ceil()
              .clamp(1, service == DashboardService.google ? 32 : 64),
          color: tint,
          filterQuality: FilterQuality.low,
          excludeFromSemantics: true,
        ),
      ),
    );
  }
}
