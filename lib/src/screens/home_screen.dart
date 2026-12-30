import '../widgets/page_insets.dart';
import '../widgets/fluid_page.dart';

import 'package:go_router/go_router.dart';

import 'package:arcadiaplus/src/widgets/ip_assessment_card.dart';
import 'package:arcadiaplus/src/services/exit_ip_service.dart';
import 'package:arcadiaplus/src/services/ip_probe_client.dart';

import 'dart:async';
import 'dart:io';

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/widgets/traffic_summary_card.dart';
import 'package:arcadiaplus/src/widgets/status_card.dart';
import 'package:arcadiaplus/src/widgets/quick_actions.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/rust/types.dart';

import '../services/dashboard_layout.dart';
import '../services/dashboard_diagnostics.dart';
import '../services/platform_proxy_service.dart' show PlatformProxyService;
import '../services/storage_service.dart';
import '../widgets/dashboard_layout_editor.dart';
import '../widgets/dashboard_surface.dart';
import '../widgets/network_speed_card.dart';
import '../widgets/service_checks_card.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.createDiagnostics});

  final DashboardDiagnostics Function()? createDiagnostics;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

typedef _DashboardStatus = ({
  bool isRunning,
  bool isLoading,
  bool unavailable,
  bool localFilter,
  AndroidVpnStartupPhase? androidStartup,
  String? error,
  ProbeListener? listener,
});

class _HomeScreenState extends State<HomeScreen> with RouteAware {
  /// Held so the claim can be released from `dispose`, where looking the
  /// provider up through the context is no longer safe.
  AppStateProvider? _appState;
  ExitIpController? _exit;
  late final _diagnostics =
      widget.createDiagnostics?.call() ?? DashboardDiagnostics();

  /// Whether this screen is the route on top. A route that is covered stays
  /// mounted and keeps rebuilding, so it must not also keep a poll alive.
  bool _onTop = true;
  bool _visibleDestination = true;

  /// Whether the live-stats claim is held right now, so it is taken and
  /// released exactly once.
  bool _claiming = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visibleDestination = TickerMode.valuesOf(context).enabled;

    final route = ModalRoute.of(context);
    if (route != null) {
      routeObserver.subscribe(this, route);
      _onTop = route.isCurrent;
    }

    final appState = context.read<AppStateProvider>();
    if (!identical(appState, _appState)) {
      _appState?.removeListener(_syncDiagnostics);
      if (_claiming) {
        _appState?.releaseLiveStats();
        _claiming = false;
      }
      _appState = appState;
      appState.addListener(_syncDiagnostics);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) appState.refreshStatus();
      });
    }
    final exit = context.read<ExitIpController>();
    if (exit != _exit) {
      _exit?.hide();
      _exit = exit;
    }

    _syncClaim();
    _syncDiagnostics();
  }

  static bool _captureUnavailable(AppStateProvider state) =>
      (PlatformUtils.isOHOS && state.vpnStatusUnavailable) ||
      (Platform.isAndroid && !state.captureChecked);

  void _syncDiagnostics() {
    final app = _appState;
    if (app == null) return;
    final running = app.isServiceRunning;
    final listener = running ? app.probeListener : null;
    final platform = PlatformUtils.isOHOS
        ? PlatformProxyService.instance
        : null;
    final vpn = platform?.ohosClient;
    final available =
        !app.isLoading &&
        !_captureUnavailable(app) &&
        (!running ||
            (listener != null && listener.port > 0 && listener.port <= 65535));
    _diagnostics.configure(
      available
          ? (proxy: running, listener: listener, mode: app.proxyMode)
          : null,
      // Core measurements do not require an HTTP listener in TUN-only mode.
      coreAvailable:
          !app.isLoading &&
          !_captureUnavailable(app) &&
          (platform == null || !platform.tunModeEnabled || vpn != null),
      vpn: vpn,
      proxyRunning: running,
      visible: _onTop && _visibleDestination,
    );
  }

  /// Make the live-stats claim match "this screen is the one being looked at".
  void _syncClaim() {
    final appState = _appState;
    final visible = _onTop && _visibleDestination;
    if (appState == null || visible == _claiming) return;
    _claiming = visible;
    if (_claiming) {
      appState.retainLiveStats();
    } else {
      appState.releaseLiveStats();
    }
  }

  void _setOnTop(bool onTop) {
    if (_onTop == onTop) return;
    _onTop = onTop;
    _syncClaim();
    _syncDiagnostics();
    if (onTop) {
      _appState?.refreshStatus();
      if (!PlatformUtils.isOHOS) {
        unawaited(context.read<NetworkSettingsProvider>().refresh());
      }
    } else {
      _exit?.hide();
    }
  }

  @override
  void didPush() => _setOnTop(true);

  /// The route above this one was popped: this screen is visible again.
  @override
  void didPopNext() => _setOnTop(true);

  /// Another route was pushed on top of this one.
  @override
  void didPushNext() => _setOnTop(false);

  @override
  void didPop() => _setOnTop(false);

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    _appState?.removeListener(_syncDiagnostics);
    _diagnostics.dispose();
    _exit?.hide();
    if (_claiming) {
      _claiming = false;
      _appState?.releaseLiveStats();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final status = context.select<AppStateProvider, _DashboardStatus>(
      (state) => (
        isRunning: state.isServiceRunning,
        isLoading: state.isLoading,
        unavailable: _captureUnavailable(state),
        localFilter: state.domainFilter.enabled,
        androidStartup: Platform.isAndroid
            ? state.androidVpnStartupPhase
            : null,
        error: state.serviceError,
        listener: state.isServiceRunning ? state.probeListener : null,
      ),
    );
    final visible =
        (ModalRoute.isCurrentOf(context) ?? true) && _visibleDestination;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.maxWidth - MediaQuery.paddingOf(context).horizontal;
        // Constraints here already exclude the navigation rail. SafeArea adds
        // the system inset exactly once, including in phone landscape.
        final gutter = width < 600
            ? 12.0
            : width < 1000
            ? 16.0
            : 24.0;
        final side = ((width - 1480) / 2).clamp(gutter, double.infinity);
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final wide =
            width - 2 * side >= 844 * scale.clamp(1.0, double.infinity);
        return Scaffold(
          appBar: AppBar(
            centerTitle: false,
            titleSpacing: side,
            actionsPadding: EdgeInsetsDirectional.only(end: side),
            title: Text(
              constraints.maxWidth < MediaQuery.sizeOf(context).width - 64
                  ? l10n?.home ?? 'Home'
                  : 'ArcadiaPlus',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.headlineMedium,
            ),
            actions: [
              IconButton.filledTonal(
                icon: const Icon(Icons.dashboard_customize_rounded),
                onPressed: () => showDashboardLayoutEditor(context),
                tooltip: l10n?.dashboardLayout ?? 'Dashboard layout',
              ),
              const SizedBox(width: 4),
              IconButton.outlined(
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _refresh,
                tooltip: l10n?.refresh ?? 'Refresh',
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: _refresh,
            child: ValueListenableBuilder<DashboardLayout>(
              valueListenable: StorageService.instance.dashboardLayout,
              builder: (context, layout, _) => _DashboardContent(
                side: side,
                diagnostics: _diagnostics,
                wide: wide,
                layout: layout,
                visible: visible,
                status: status,
                exit: _exit!,
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _refresh() async {
    await context.read<AppStateProvider>().refreshStatus();
    if (mounted) await context.read<ExitIpController>().refresh();
  }
}

class _DashboardContent extends StatelessWidget {
  const _DashboardContent({
    required this.side,
    required this.diagnostics,
    required this.wide,
    required this.layout,
    required this.visible,
    required this.status,
    required this.exit,
  });

  final double side;
  final DashboardDiagnostics diagnostics;
  final bool wide;
  final DashboardLayout layout;
  final bool visible;
  final _DashboardStatus status;
  final ExitIpController exit;

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final compact = layout.density == DashboardDensity.compact;
    final gap = compact ? DashboardStyle.gap : DashboardStyle.sectionGap;
    final rows = layout.rows(wide: wide);
    Widget panel(DashboardSection section) => switch (section) {
      DashboardSection.connection => _StatusSection(snapshot: status),
      DashboardSection.actions => DashboardSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: DashboardStyle.contentGap,
          children: [
            DashboardHeading(title: section.label(l10n), icon: section.icon),
            QuickActions(onBusyChanged: diagnostics.setControlsBusy),
          ],
        ),
      ),
      DashboardSection.services => ServiceChecksCard(diagnostics: diagnostics),
      DashboardSection.traffic => const _TrafficSection(),
      DashboardSection.exit => _ExitSection(
        controller: exit,
        status: status,
        visible: visible,
      ),
      DashboardSection.speed => NetworkSpeedCard(diagnostics: diagnostics),
    };
    return SafeArea(
      top: false,
      bottom: false,
      child: CustomScrollView(
        key: const PageStorageKey('home-scroll'),
        // Keep a small prefetch window on the older HarmonyOS SDK as well.
        // ignore: deprecated_member_use
        cacheExtent: 96,
        physics: AlwaysScrollableScrollPhysics(
          parent: PlatformUtils.getScrollPhysics(context),
        ),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              side,
              compact ? 4 : 8,
              side,
              PageInsets.bottomOf(context),
            ),
            sliver: SliverList.builder(
              addAutomaticKeepAlives: false,
              itemCount: rows.length,
              findChildIndexCallback: (key) {
                final index = rows.indexWhere((row) => ValueKey(row.$1) == key);
                return index < 0 ? null : index;
              },
              itemBuilder: (context, index) {
                final (section, companion) = rows[index];
                return Padding(
                  key: ValueKey(section),
                  padding: EdgeInsets.only(bottom: gap),
                  child: MotionSection(
                    index: index,
                    child: companion != null
                        ? Table(
                            defaultVerticalAlignment:
                                TableCellVerticalAlignment.intrinsicHeight,
                            columnWidths: {
                              0: const FlexColumnWidth(),
                              1: FixedColumnWidth(gap),
                              2: const FlexColumnWidth(),
                            },
                            children: [
                              TableRow(
                                children: [
                                  panel(section),
                                  const SizedBox.shrink(),
                                  panel(companion),
                                ],
                              ),
                            ],
                          )
                        : panel(section),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The sliver mounts this section as it approaches the viewport.
class _ExitSection extends StatefulWidget {
  const _ExitSection({
    required this.controller,
    required this.status,
    required this.visible,
  });

  final ExitIpController controller;
  final _DashboardStatus status;
  final bool visible;

  @override
  State<_ExitSection> createState() => _ExitSectionState();
}

class _ExitSectionState extends State<_ExitSection> {
  @override
  void didUpdateWidget(_ExitSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) oldWidget.controller.hide();
  }

  @override
  void dispose() {
    widget.controller.hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    widget.controller.configure(
      useProxy: status.isRunning,
      port: status.listener?.port ?? 0,
      listener: status.listener,
      active:
          widget.visible &&
          !status.unavailable &&
          !status.isLoading &&
          (!status.isRunning || status.listener != null),
    );
    return const IpAssessmentCard();
  }
}

class _StatusSection extends StatelessWidget {
  const _StatusSection({required this.snapshot});

  final _DashboardStatus snapshot;

  @override
  Widget build(BuildContext context) {
    final profile = context
        .select<ProfilesProvider?, ({bool empty, bool needsSelection})>(
          (p) => (
            empty: p?.profiles.isEmpty ?? true,
            needsSelection:
                p?.activeProfileId == null && !(p?.isLoading ?? false),
          ),
        );
    final chooseProfile =
        !snapshot.isRunning &&
        !snapshot.isLoading &&
        !snapshot.localFilter &&
        profile.needsSelection;
    final l10n = AppLocalizations.of(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return StatusCard(
      startingLabel: switch (snapshot.androidStartup) {
        AndroidVpnStartupPhase.preparing =>
          zh ? '正在加载配置和规则' : 'Loading profile and rules',
        AndroidVpnStartupPhase.startingCore =>
          zh ? '正在启动 Corduit' : 'Starting Corduit',
        AndroidVpnStartupPhase.connecting =>
          zh ? '正在建立 Android 网络接管' : 'Starting Android network capture',
        null => null,
      },
      setupAction: chooseProfile
          ? (profile.empty
                ? l10n?.addProfile ?? 'Add profile'
                : l10n?.profiles ?? 'Profiles')
          : null,
      error: snapshot.error?.startsWith('VPN_BUSY:') == true
          ? (zh
                ? '其他 VPN 正在运行。要保留该连接，可在已授权的设备上选择 Root 接管。使用普通 VPN 前请先断开现有连接。'
                : 'Another VPN is active. To keep it connected, select Root capture on an authorized device. To use Android VPN, disconnect the other VPN first.')
          : snapshot.error,
      errorAction: snapshot.error?.contains('DNS') == true
          ? TextButton.icon(
              onPressed: () => context.push('/dns-settings'),
              icon: const Icon(Icons.dns_outlined),
              label: Text(
                AppLocalizations.of(context)?.dnsSettings ?? 'DNS settings',
              ),
            )
          : null,
      hint: chooseProfile
          ? (profile.empty
                ? l10n?.addProfileHint ?? 'Add a profile to get started'
                : l10n?.noActiveProfile ?? 'Select a profile first')
          : null,
      stats: const _EngineStats(),
      isRunning: snapshot.isRunning,
      isLoading: snapshot.isLoading,
      statusUnavailable: snapshot.unavailable,
      onStartStop: () {
        final appState = context.read<AppStateProvider>();
        if (appState.isServiceRunning) {
          appState.stopService();
        } else if (chooseProfile) {
          context.go('/profiles');
        } else {
          appState.startService();
        }
      },
    );
  }
}

class _EngineStats extends StatelessWidget {
  const _EngineStats();

  @override
  Widget build(BuildContext context) {
    final status = context.select<AppStateProvider, ProxyStatus?>(
      (state) => state.proxyStatus,
    );
    if (status == null) return const SizedBox.shrink();
    final l10n =
        AppLocalizations.of(context) ??
        AppLocalizations(Localizations.localeOf(context));
    final s = status.uptime.toInt();
    final uptime = s >= 3600
        ? '${s ~/ 3600}h ${s ~/ 60 % 60}m'
        : s >= 60
        ? '${s ~/ 60}m'
        : '${s}s';
    final style = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      spacing: 12,
      runSpacing: 4,
      children: [
        Text(
          '${l10n.activeConnections}  ${status.connectionCount}',
          style: style,
        ),
        Text('${l10n.uptime}  $uptime', style: style),
      ],
    );
  }
}

class _TrafficSection extends StatelessWidget {
  const _TrafficSection();

  @override
  Widget build(BuildContext context) {
    return Selector<AppStateProvider, ({TrafficStats? stats, bool running})>(
      selector: (_, appState) =>
          (stats: appState.trafficStats, running: appState.isServiceRunning),
      builder: (context, snapshot, _) =>
          TrafficSummaryCard(stats: snapshot.stats, running: snapshot.running),
    );
  }
}
