import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';

import 'package:arcadiaplus/src/widgets/routing_mode_selector.dart';

import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/utils/animation_utils.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';

import '../theme/app_shapes.dart';
import 'dashboard_surface.dart';

class QuickActions extends StatefulWidget {
  const QuickActions({super.key, this.onBusyChanged});

  final ValueChanged<bool>? onBusyChanged;

  @override
  State<QuickActions> createState() => _QuickActionsState();
}

class _QuickActionsState extends State<QuickActions> {
  bool _isProxyLoading = false;
  bool _isTunLoading = false;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    // Mobile sessions publish their state when the app attaches or resumes.
    if (Platform.isAndroid || PlatformUtils.isOHOS) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<NetworkSettingsProvider>().refresh();
    });
  }

  Future<void> _toggleSystemProxy(
    bool enable,
    NetworkSettingsProvider networkSettings,
  ) async {
    if (_isProxyLoading || _isUpdating) return;

    if (Platform.isAndroid || PlatformUtils.isOHOS) {
      return;
    }

    setState(() {
      _isProxyLoading = true;
      _isUpdating = true;
    });
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged?.call(true);

    try {
      await networkSettings.setSystemProxy(enable);
      AnimationUtils.mediumHaptic();
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showSnackBar(
        enable
            ? (l10n?.systemProxyEnabled ?? 'System proxy enabled')
            : (l10n?.systemProxyDisabled ?? 'System proxy disabled'),
      );
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showSnackBar(
        enable
            ? (l10n?.enableSystemProxyFailed ?? 'Failed to enable system proxy')
            : (l10n?.disableSystemProxyFailed ??
                  'Failed to disable system proxy'),
        isError: true,
      );
    } finally {
      onBusyChanged?.call(false);
      if (mounted) {
        setState(() {
          _isProxyLoading = false;
          _isUpdating = false;
        });
      }
    }
  }

  Future<void> _toggleTunMode(
    bool enable,
    NetworkSettingsProvider networkSettings,
  ) async {
    if (_isTunLoading || _isUpdating) return;

    setState(() {
      _isTunLoading = true;
      _isUpdating = true;
    });
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged?.call(true);

    try {
      await networkSettings.setTunEnabled(enable);
      AnimationUtils.mediumHaptic();
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showSnackBar(
        '${l10n?.tunMode ?? "TUN Mode"} ${enable ? (l10n?.enabled ?? "enabled") : (l10n?.disabled ?? "disabled")}',
      );
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      _showSnackBar(
        '${l10n?.failed ?? "Failed"}: ${l10n?.tunMode ?? "TUN Mode"}',
        isError: true,
      );
    } finally {
      onBusyChanged?.call(false);
      if (mounted) {
        setState(() {
          _isTunLoading = false;
          _isUpdating = false;
        });
      }
    }
  }

  Future<void> _switchProxyMode(ProxyMode mode) async {
    if (_isUpdating) return;
    final appState = context.read<AppStateProvider>();

    setState(() {
      _isUpdating = true;
    });
    final onBusyChanged = widget.onBusyChanged;
    onBusyChanged?.call(true);

    try {
      final success = await appState.setProxyMode(mode);
      if (!mounted) return;
      if (!success) {
        final l10n = AppLocalizations.of(context);
        _showSnackBar(
          '${l10n?.failed ?? 'Failed'}: ${mode.name}',
          isError: true,
        );
        return;
      }
      AnimationUtils.selectionHaptic();
    } finally {
      onBusyChanged?.call(false);
      if (mounted) {
        setState(() {
          _isUpdating = false;
        });
      }
    }
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMobile =
        PlatformUtils.isOHOS ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;

    final state = context
        .select<
          AppStateProvider,
          ({ProxyMode mode, bool loading, bool running})
        >(
          (value) => (
            mode: value.proxyMode,
            loading: value.isLoading,
            running: value.isServiceRunning,
          ),
        );
    final network = context.watch<NetworkSettingsProvider>();
    final l10n = AppLocalizations.of(context);
    final routeAction = state.mode == ProxyMode.direct
        ? null
        : TextButton.icon(
            onPressed: () => state.mode == ProxyMode.global
                ? context.go('/proxies?group=GLOBAL')
                : context.push('/rules'),
            icon: Icon(
              state.mode == ProxyMode.global
                  ? Icons.dns_outlined
                  : Icons.rule_outlined,
              size: 18,
            ),
            label: Text(
              state.mode == ProxyMode.global
                  ? '${l10n?.proxies ?? 'Proxies'} · GLOBAL'
                  : l10n?.rulesOpen ?? 'Rule diagnostics',
            ),
          );
    final rootCapture =
        Platform.isAndroid &&
        (network.rootActive || network.rootCleanupPending);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: DashboardStyle.gap,
      children: [
        RoutingModeSelector(
          mode: state.mode,
          mobile: isMobile,
          tonal: true,
          pending: _isUpdating,
          onChanged: _isUpdating || state.loading ? null : _switchProxyMode,
        ),
        if (isMobile && !rootCapture)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: DashboardStyle.gap,
            children: [
              ?routeAction,
              _CaptureSummary(
                isRunning: state.running,
                isTunEnabled: network.tunEnabled,
              ),
            ],
          )
        else if (routeAction != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: routeAction,
          ),
        if (rootCapture)
          Card.filled(
            margin: EdgeInsets.zero,
            shape: AppShapes.largeControl,
            child: ListTile(
              leading: Icon(
                network.rootCleanupPending
                    ? Icons.warning_amber_rounded
                    : Icons.admin_panel_settings_outlined,
              ),
              title: Text(l10n?.rootCapture ?? 'Transparent TCP capture'),
              subtitle: Text(
                network.rootCleanupPending
                    ? (l10n?.rootCleanupPending ?? 'Root cleanup incomplete')
                    : (l10n?.rootCaptureScope ??
                          'New IPv4 TCP connections only'),
              ),
            ),
          ),
        if (!isMobile) _buildDesktopLayout(network, state.running),
      ],
    );
  }

  Widget _buildDesktopLayout(
    NetworkSettingsProvider networkSettings,
    bool isServiceRunning,
  ) {
    final l10n = AppLocalizations.of(context);

    // Both switches configure a route to the local mixed port, so with the
    // engine stopped they would only point this machine at a port nobody
    // listens on. Offering them anyway is how "the proxy is on" and "the
    // internet is gone" come together.
    final systemProxyCard = _ProxyCard(
      icon: Icons.language_rounded,
      title: l10n?.systemProxy ?? 'System Proxy',
      description: isServiceRunning || networkSettings.systemProxy
          ? (l10n?.setSystemHttpSocksProxy ?? 'Set system HTTP/SOCKS proxy')
          : null,
      isEnabled: networkSettings.systemProxy,
      isLoading: _isProxyLoading,
      enabled: isServiceRunning,
      onToggle: (enable) => _toggleSystemProxy(enable, networkSettings),
    );
    final tunCard = _ProxyCard(
      icon: Icons.router_rounded,
      title: l10n?.tunMode ?? 'TUN Mode',
      description: isServiceRunning || networkSettings.tunEnabled
          ? (l10n?.tunModeDesc ?? 'Requires administrator privileges')
          : null,
      isEnabled: networkSettings.tunEnabled,
      isLoading: _isTunLoading,
      enabled: isServiceRunning,
      onToggle: (enable) => _toggleTunMode(enable, networkSettings),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            MediaQuery.textScalerOf(context).scale(360)) {
          return Column(
            spacing: DashboardStyle.gap,
            children: [systemProxyCard, tunCard],
          );
        }

        return Row(
          spacing: DashboardStyle.gap,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: systemProxyCard),
            Expanded(child: tunCard),
          ],
        );
      },
    );
  }
}

class _CaptureSummary extends StatelessWidget {
  const _CaptureSummary({required this.isRunning, required this.isTunEnabled});
  final bool isRunning;
  final bool isTunEnabled;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final unavailable =
        PlatformUtils.isOHOS &&
        context.select<AppStateProvider, bool>(
          (app) => app.vpnStatusUnavailable,
        );
    final localOnly =
        !PlatformUtils.isOHOS && defaultTargetPlatform == TargetPlatform.iOS;
    final active = !unavailable && isRunning && (localOnly || isTunEnabled);
    final label = localOnly
        ? l10n?.localProxy ?? 'Local proxy'
        : l10n?.vpnProxy ?? 'VPN Proxy';
    final status = unavailable
        ? l10n?.vpnStatusUnavailable ?? 'VPN status unavailable'
        : active
        ? l10n?.enabled ?? 'Enabled'
        : l10n?.disabled ?? 'Disabled';
    return DecoratedBox(
      key: const ValueKey('capture-summary'),
      decoration: ShapeDecoration(
        color: colors.surfaceContainerLow,
        shape: AppShapes.pill,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 5,
          runSpacing: 2,
          children: [
            Icon(
              active ? Icons.check_rounded : Icons.shield_outlined,
              size: 15,
              color: active ? colors.primary : colors.onSurfaceVariant,
            ),
            Text(label, style: theme.textTheme.labelMedium),
            Text(
              status,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProxyCard extends StatelessWidget {
  const _ProxyCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.isEnabled,
    required this.isLoading,
    required this.enabled,
    required this.onToggle,
  });
  final IconData icon;
  final String title;
  final String? description;
  final bool isEnabled;
  final bool isLoading;
  final bool enabled;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final interactive = !isLoading && (enabled || isEnabled);
    final colors = Theme.of(context).colorScheme;
    return Card.filled(
      margin: EdgeInsets.zero,
      color: isEnabled ? colors.secondaryContainer : colors.surfaceContainer,
      shape: AppShapes.largeControl,
      child: LayoutBuilder(
        builder: (context, constraints) => SwitchListTile(
          dense: true,
          value: isEnabled,
          onChanged: interactive ? onToggle : null,
          title: Text(
            title,
            style: Theme.of(context).textTheme.labelLarge
                ?.copyWith(color: colors.onSurface),
          ),
          subtitle: description == null ? null : Text(description!),
          secondary: constraints.maxWidth < 208
              ? null
              : isLoading
              ? SizedBox.square(
                  dimension: 24,
                  child: MediaQuery.disableAnimationsOf(context)
                      ? const Icon(Icons.hourglass_top_rounded)
                      : const CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  icon,
                  color: isEnabled ? colors.primary : colors.onSurfaceVariant,
                ),
          shape: AppShapes.largeControl,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
        ),
      ),
    );
  }
}
