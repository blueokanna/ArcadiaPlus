import '../widgets/page_insets.dart';
import '../widgets/fluid_page.dart';

import 'package:go_router/go_router.dart';

import 'package:arcadiaplus/src/widgets/theme_picker.dart';
import 'package:arcadiaplus/src/widgets/exit_identity.dart';
import 'package:arcadiaplus/src/widgets/ip_assessment_card.dart';
import 'package:arcadiaplus/src/widgets/memory_info_card.dart';
import 'package:arcadiaplus/src/services/exit_ip_service.dart';
import 'package:arcadiaplus/src/services/ip_probe_client.dart';

import 'dart:async';
import 'dart:io';

import 'package:arcadiaplus/src/theme/app_motion.dart';

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/providers/theme_provider.dart';
import 'package:arcadiaplus/src/widgets/traffic_chart.dart';
import 'package:arcadiaplus/src/widgets/status_card.dart';
import 'package:arcadiaplus/src/widgets/quick_actions.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/utils/responsive_utils.dart';
import 'package:arcadiaplus/src/utils/device_info_utils.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';
import 'package:arcadiaplus/src/utils/app_lifecycle.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/rust/types.dart';

import '../services/dashboard_layout.dart';
import '../services/storage_service.dart';
import '../widgets/dashboard_layout_editor.dart';

// Default traffic stats when service is not running
final _defaultTrafficStats = TrafficStats(
  directUpload: BigInt.zero,
  directDownload: BigInt.zero,
  proxyUpload: BigInt.zero,
  proxyDownload: BigInt.zero,
  upload: BigInt.zero,
  download: BigInt.zero,
  uploadSpeed: BigInt.zero,
  downloadSpeed: BigInt.zero,
);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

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
      if (_claiming) {
        _appState?.releaseLiveStats();
        _claiming = false;
      }
      _appState = appState;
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
        unavailable:
            (PlatformUtils.isOHOS && state.vpnStatusUnavailable) ||
            (Platform.isAndroid && !state.captureChecked),
        localFilter: state.domainFilter.enabled,
        androidStartup: Platform.isAndroid
            ? state.androidVpnStartupPhase
            : null,
        error: state.serviceError,
        listener: state.isServiceRunning ? state.probeListener : null,
      ),
    );
    final canProbe =
        !status.unavailable &&
        !status.isLoading &&
        (!status.isRunning || status.listener != null);
    final visible =
        (ModalRoute.isCurrentOf(context) ?? true) && _visibleDestination;
    _exit!.configure(
      useProxy: status.isRunning,
      port: status.listener?.port ?? 0,
      listener: status.listener,
      active: visible && canProbe,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'ArcadiaPlus',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.palette_outlined),
            onPressed: () =>
                showThemePicker(context, context.read<ThemeProvider>()),
            tooltip: l10n?.changeTheme ?? 'Change theme',
          ),
          IconButton(
            icon: const Icon(Icons.dashboard_customize_outlined),
            onPressed: () => showDashboardLayoutEditor(context),
            tooltip: l10n?.dashboardLayout ?? 'Dashboard layout',
          ),
          IconButton(
            icon: const Icon(Icons.refresh_outlined),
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
            layout: layout,
            connection: _StatusSection(snapshot: status, canProbe: canProbe),
          ),
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    await context.read<AppStateProvider>().refreshStatus();
    if (mounted) await context.read<ExitIpController>().refresh();
  }
}

class _DashboardContent extends StatelessWidget {
  const _DashboardContent({required this.layout, required this.connection});

  final DashboardLayout layout;
  final Widget connection;

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final padding = ResponsiveUtils.getResponsivePadding(context);
    final compact = layout.density == DashboardDensity.compact;
    final gap = compact ? 12.0 : 24.0;
    final sections = layout.order
        .where((section) => !layout.hidden.contains(section))
        .toList();
    return SafeArea(
      top: false,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = ((constraints.maxWidth - 1120) / 2).clamp(
            padding.left,
            double.infinity,
          );
          final columns =
              constraints.maxWidth - side * 2 >= 840 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 19
              ? 2
              : 1;

          Widget panel(int index) {
            final section = sections[index];
            final child = switch (section) {
              DashboardSection.connection => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [connection, const _ServiceStatsSection()],
              ),
              DashboardSection.actions => _DashboardPanel(
                section: section,
                l10n: l10n,
                compact: compact,
                child: const QuickActions(),
              ),
              DashboardSection.traffic => _DashboardPanel(
                section: section,
                l10n: l10n,
                compact: compact,
                child: const _TrafficSection(),
              ),
              DashboardSection.exit => const IpAssessmentCard(),
              DashboardSection.system => _SystemInfoSection(compact: compact),
            };
            return MotionSection(
              key: ValueKey(section),
              index: index,
              child: child,
            );
          }

          return CustomScrollView(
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
                  compact ? 8 : padding.top,
                  side,
                  gap + PageInsets.bottomOf(context),
                ),
                sliver: SliverList.builder(
                  addAutomaticKeepAlives: false,
                  itemCount: (sections.length + columns - 1) ~/ columns,
                  itemBuilder: (context, row) {
                    final index = row * columns;
                    return Padding(
                      padding: EdgeInsets.only(bottom: gap),
                      child: columns == 2 && index + 1 < sections.length
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: gap,
                              children: [
                                Expanded(child: panel(index)),
                                Expanded(child: panel(index + 1)),
                              ],
                            )
                          : panel(index),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DashboardPanel extends StatelessWidget {
  const _DashboardPanel({
    required this.section,
    required this.l10n,
    required this.compact,
    required this.child,
  });

  final DashboardSection section;
  final AppLocalizations l10n;
  final bool compact;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: compact ? 8 : 14,
    children: [
      _sectionHeader(context, section.label(l10n), section.icon),
      child,
    ],
  );
}

String _deviceModel() {
  if (Platform.isAndroid) {
    return DeviceInfoUtils.model;
  } else if (Platform.isWindows) {
    return 'Windows PC';
  } else if (Platform.isMacOS) {
    return 'Mac';
  } else if (Platform.isLinux) {
    return 'Linux PC';
  }
  return 'Unknown Device';
}

Widget _sectionHeader(BuildContext context, String title, IconData icon) {
  final colorScheme = Theme.of(context).colorScheme;
  final textTheme = Theme.of(context).textTheme;
  final iconSize = ResponsiveUtils.getIconSize(context);

  return Row(
    children: [
      Icon(icon, size: iconSize * 0.9, color: colorScheme.onSurfaceVariant),
      SizedBox(width: ResponsiveUtils.getSpacing(context)),
      Flexible(
        child: Text(
          title,
          style: textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
            color: colorScheme.onSurface,
          ),
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
  );
}

class _StatusSection extends StatelessWidget {
  const _StatusSection({required this.snapshot, required this.canProbe});

  final _DashboardStatus snapshot;
  final bool canProbe;

  @override
  Widget build(BuildContext context) {
    final exit = context.read<ExitIpController>();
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
      serviceLabel: Platform.isAndroid
          ? (zh ? 'Corduit 内核' : 'Corduit engine')
          : PlatformUtils.isIOS
          ? (zh ? '本地代理' : 'Local proxy')
          : null,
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
      identity: !canProbe
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (chooseProfile)
                  Text(
                    profile.empty
                        ? l10n?.addProfileHint ?? 'Add a profile to get started'
                        : l10n?.noActiveProfile ?? 'Select a profile first',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ListenableBuilder(
                  listenable: exit,
                  builder: (context, _) => ExitIdentity(
                    report: exit.report,
                    ipv6: exit.ipv6?.ip,
                    loading: exit.loading,
                    failed: exit.failed,
                    onRefresh: exit.refresh,
                  ),
                ),
              ],
            ),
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

/// Risk and usage remain available when the proxy is stopped.
class _ServiceStatsSection extends StatelessWidget {
  const _ServiceStatsSection();

  @override
  Widget build(BuildContext context) {
    return Selector<AppStateProvider, ProxyStatus?>(
      selector: (_, appState) =>
          appState.isServiceRunning ? appState.proxyStatus : null,
      builder: (context, status, _) => AppMotion.resize(
        context,
        curve: AnimationUtils.curveEmphasized,
        child: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: ServiceStatsCard(
            proxyStatus: status,
            assessment: const RiskSummary(),
          ),
        ),
      ),
    );
  }
}

class _TrafficSection extends StatelessWidget {
  const _TrafficSection();

  @override
  Widget build(BuildContext context) {
    return Selector<
      AppStateProvider,
      ({
        TrafficStats traffic,
        BigInt downloadSpeed,
        BigInt uploadSpeed,
        bool isRunning,
      })
    >(
      selector: (_, appState) => (
        traffic: appState.trafficStats ?? _defaultTrafficStats,
        downloadSpeed: appState.currentDownloadSpeed,
        uploadSpeed: appState.currentUploadSpeed,
        isRunning: appState.isServiceRunning,
      ),
      builder: (context, snapshot, _) => RepaintBoundary(
        child: TrafficChart(
          showIpInfo: false,
          trafficStats: snapshot.traffic,
          downloadSpeed: snapshot.downloadSpeed,
          uploadSpeed: snapshot.uploadSpeed,
          isProxyRunning: snapshot.isRunning,
        ),
      ),
    );
  }
}

class _SystemInfoSection extends StatelessWidget {
  const _SystemInfoSection({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));

    return Selector<AppStateProvider, (SystemInfo?, int?)>(
      selector: (_, appState) =>
          (appState.systemInfo, appState.peakResidentBytes),
      builder: (context, snapshot, _) {
        final (systemInfo, peak) = snapshot;
        if (systemInfo == null) return const SizedBox.shrink();
        return _DashboardPanel(
          section: DashboardSection.system,
          l10n: l10n,
          compact: compact,
          child: MemoryInfoCard(
            info: systemInfo,
            device: _deviceModel(),
            peakResidentBytes: peak,
          ),
        );
      },
    );
  }
}
