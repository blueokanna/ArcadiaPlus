import '../widgets/page_insets.dart';
import '../widgets/android_capture_settings.dart';
import '../widgets/network_capture_panel.dart';

import 'dart:io';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/network_settings_provider.dart';
import 'package:arcadiaplus/src/services/domain_filter_settings.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/utils/navigation.dart';
import 'package:arcadiaplus/src/utils/platform_utils.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/widgets/adaptive_list_tile.dart';
import 'package:arcadiaplus/src/widgets/uwp_loopback_dialog.dart';

class NetworkSettingsScreen extends StatefulWidget {
  const NetworkSettingsScreen({super.key});

  @override
  State<NetworkSettingsScreen> createState() => _NetworkSettingsScreenState();
}

class _NetworkSettingsScreenState extends State<NetworkSettingsScreen> {
  final TextEditingController _bypassDomainsController =
      TextEditingController();
  final _domainFilterController = TextEditingController();
  bool _isApplyingDomainFilter = false;
  bool _invalidFilterPattern = false;

  /// Both switches write a route to the local mixed port, and the platform can
  /// take a moment over it. Without this a second tap would race the first one
  /// and leave the switch showing whichever answer came back last.
  bool _isApplyingProxy = false;
  bool _isApplyingTun = false;

  @override
  void initState() {
    super.initState();
    // The switches show what the platform is doing, and the platform can have
    // changed while this screen was elsewhere in the stack.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (PlatformUtils.isOHOS) {
        context.read<AppStateProvider>().refreshStatus();
      } else {
        context.read<NetworkSettingsProvider>().refresh();
      }
    });
  }

  @override
  void dispose() {
    _bypassDomainsController.dispose();
    _domainFilterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);
    final isServiceRunning = context.select<AppStateProvider, bool>(
      (appState) => appState.isServiceRunning,
    );
    final unavailable =
        PlatformUtils.isOHOS &&
        context.select<AppStateProvider, bool>(
          (app) => app.vpnStatusUnavailable,
        );
    final serviceBusy =
        (Platform.isAndroid || PlatformUtils.isOHOS) &&
        context.select<AppStateProvider, bool>((app) => app.isLoading);
    final canChangeTun =
        !_isApplyingTun && !_isApplyingDomainFilter && !serviceBusy;
    final stoppedHint =
        l10n?.serviceNotRunning ?? 'ArcadiaPlus service is not running';

    return Consumer<NetworkSettingsProvider>(
      builder: (context, networkSettings, child) {
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n?.network ?? 'Network'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => popOrGoSettings(context),
              tooltip: l10n?.back ?? 'Back',
            ),
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: ListView(
                padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
                children: [
                  if (Platform.isAndroid)
                    AndroidCaptureSettings(
                      busy: !canChangeTun,
                      root: networkSettings.rootOwnsTunnel,
                    )
                  else ...[
                    if (networkSettings.supportsSystemProxy) ...[
                      NetworkCapturePanel(
                        icon: Icons.public_rounded,
                        title: l10n?.systemProxy ?? 'System Proxy',
                        active: networkSettings.systemProxy,
                        description: networkSettings.systemProxy
                            ? l10n?.enabled ?? 'Enabled'
                            : isServiceRunning
                            ? l10n?.disabled ?? 'Disabled'
                            : stoppedHint,
                        control: Switch(
                          value: networkSettings.systemProxy,
                          onChanged:
                              (isServiceRunning ||
                                      networkSettings.systemProxy) &&
                                  !_isApplyingProxy &&
                                  canChangeTun
                              ? _applySystemProxy
                              : null,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    NetworkCapturePanel(
                      title: PlatformUtils.isIOS
                          ? l10n?.localProxy ?? 'Local proxy'
                          : PlatformUtils.isOHOS
                          ? l10n?.vpnProxy ?? 'VPN Proxy'
                          : l10n?.tunMode ?? 'TUN Mode',
                      icon: PlatformUtils.isIOS
                          ? Icons.devices_rounded
                          : Icons.router_rounded,
                      active: PlatformUtils.isIOS
                          ? isServiceRunning
                          : !unavailable &&
                                !networkSettings.tunNeedsCleanup &&
                                networkSettings.tunEnabled,
                      description: PlatformUtils.isIOS
                          ? (l10n ?? AppLocalizations(const Locale('en')))
                                .localProxyDescription
                          : unavailable
                          ? l10n?.vpnStatusUnavailable ??
                                'VPN status unavailable'
                          : networkSettings.tunNeedsCleanup
                          ? (Localizations.localeOf(context).languageCode ==
                                    'zh'
                                ? '隧道仍需清理'
                                : 'Tunnel cleanup required')
                          : networkSettings.tunEnabled
                          ? l10n?.enabled ?? 'Enabled'
                          : PlatformUtils.isOHOS
                          ? l10n?.disabled ?? 'Disabled'
                          : isServiceRunning
                          ? l10n?.tunModeDesc ??
                                'Requires administrator privileges'
                          : stoppedHint,
                      control: PlatformUtils.isIOS
                          ? null
                          : unavailable || networkSettings.tunNeedsCleanup
                          ? IconButton(
                              tooltip: l10n?.stopService ?? 'Stop Service',
                              icon: const Icon(Icons.stop_circle_outlined),
                              onPressed: canChangeTun && !_isApplyingProxy
                                  ? () => _applyTun(false)
                                  : null,
                            )
                          : Switch(
                              value: networkSettings.tunEnabled,
                              onChanged:
                                  canChangeTun &&
                                      !_isApplyingProxy &&
                                      (PlatformUtils.isOHOS ||
                                          isServiceRunning ||
                                          networkSettings.tunEnabled)
                                  ? _applyTun
                                  : null,
                            ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  _buildDomainFilter(context),
                  const SizedBox(height: 24),

                  if (networkSettings.supportsSystemProxy) ...[
                    _buildSectionHeader(
                      context,
                      l10n?.bypassDomains ?? 'Bypass Domains',
                      Icons.block_outlined,
                    ),
                    Card(
                      elevation: 0,
                      color: colorScheme.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: colorScheme.primaryContainer.withValues(
                                  alpha: 0.3,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.info_outline,
                                    size: 20,
                                    color: colorScheme.primary,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      l10n?.bypassDomainsDesc ?? 'Only effective when system proxy is enabled',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _bypassDomainsController,
                                    decoration: InputDecoration(
                                      hintText: 'example.com',
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 12,
                                          ),
                                      filled: true,
                                      fillColor:
                                          colorScheme.surfaceContainerHighest,
                                    ),
                                    onSubmitted: (value) {
                                      if (value.trim().isNotEmpty) {
                                        networkSettings.addBypassDomain(
                                          value.trim(),
                                        );
                                        _bypassDomainsController.clear();
                                      }
                                    },
                                  ),
                                ),
                                const SizedBox(width: 12),
                                FilledButton.icon(
                                  onPressed: () {
                                    final domain = _bypassDomainsController.text
                                        .trim();
                                    if (domain.isNotEmpty) {
                                      networkSettings.addBypassDomain(domain);
                                      _bypassDomainsController.clear();
                                    }
                                  },
                                  icon: const Icon(Icons.add),
                                  label: Text(l10n?.add ?? 'Add'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              l10n?.bypassDomainsHint ??
                                  'Host names, *.suffix patterns, addresses and CIDR '
                                      'blocks are all accepted; a platform that '
                                      'cannot match a block is given the equivalent '
                                      'wildcards.',
                              style: textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            if (networkSettings.bypassDomains.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: networkSettings.bypassDomains.map((
                                  domain,
                                ) {
                                  return Chip(
                                    label: Text(domain),
                                    deleteIcon: const Icon(
                                      Icons.close,
                                      size: 18,
                                    ),
                                    onDeleted: () => networkSettings
                                        .removeBypassDomain(domain),
                                    backgroundColor:
                                        colorScheme.surfaceContainerHigh,
                                    side: BorderSide.none,
                                  );
                                }).toList(),
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  onPressed: () => networkSettings
                                      .restoreDefaultBypassDomains(),
                                  icon: const Icon(
                                    Icons.settings_backup_restore,
                                  ),
                                  label: Text(
                                    l10n?.bypassDomainsRestoreDefaults ??
                                        'Restore default entries',
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),
                  ],

                  if (Platform.isAndroid) ...[
                    const SizedBox(height: 16),
                    Card(
                      child: AdaptiveListTile(
                        leading: const Icon(Icons.dashboard_customize_outlined),
                        title: Text(
                          Localizations.localeOf(context).languageCode == 'zh'
                              ? '添加快捷设置磁贴'
                              : 'Add Quick Settings tile',
                        ),
                        subtitle: Text(
                          Localizations.localeOf(context).languageCode == 'zh'
                              ? '从系统控制面板快速连接或停止 VPN'
                              : 'Connect or disconnect VPN from Quick Settings',
                        ),
                        onTap: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final chinese =
                              Localizations.localeOf(context).languageCode ==
                              'zh';
                          try {
                            final result = await PlatformProxyService.instance
                                .requestQuickSettingsTile();
                            if (result == -1) {
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    chinese
                                        ? '打开快捷设置，点击编辑，然后添加 ArcadiaPlus 磁贴。'
                                        : 'Open Quick Settings, tap Edit, and add ArcadiaPlus.',
                                  ),
                                ),
                              );
                            }
                          } catch (error) {
                            messenger.showSnackBar(
                              SnackBar(content: Text('$error')),
                            );
                          }
                        },
                      ),
                    ),
                  ],

                  // Windows UWP 回环
                  if (Platform.isWindows) ...[
                    const SizedBox(height: 24),
                    _buildSectionHeader(
                      context,
                      l10n?.uwpLoopback ?? 'UWP Loopback',
                      Icons.window_outlined,
                    ),
                    Card(
                      elevation: 0,
                      color: colorScheme.surfaceContainerLow,
                      child: Column(
                        children: [
                          AdaptiveListTile(
                            title: Text(
                              l10n?.uwpLoopbackTool ?? 'UWP Loopback Tool',
                            ),
                            subtitle: Text(
                              l10n?.uwpLoopbackToolDesc ?? 'Allow AppContainer apps to reach the local proxy',
                            ),
                            leading: Icon(
                              Icons.build_outlined,
                              color: colorScheme.primary,
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => UwpLoopbackDialog.show(context),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    _buildUwpInfoCard(context),
                  ],

                  const SizedBox(height: 32),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDomainFilter(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final (filter, serviceBusy) = context
        .select<AppStateProvider, (DomainFilterSettings, bool)>(
          (app) => (app.domainFilter, app.isLoading),
        );
    final busy = serviceBusy || _isApplyingDomainFilter || _isApplyingTun;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerLow,
      child: Column(
        children: [
          SwitchListTile(
            value: filter.enabled,
            onChanged: busy
                ? null
                : (value) =>
                      _applyDomainFilter(filter.copyWith(enabled: value)),
            secondary: const Icon(Icons.filter_alt_outlined),
            title: Text(l10n.domainFilter),
            subtitle: Text(l10n.domainFilterDescription),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _domainFilterController,
                  enabled: !busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: 'example.com',
                    errorText: _invalidFilterPattern
                        ? l10n.domainFilterInvalid
                        : null,
                    errorMaxLines: 3,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: l10n.add,
                      onPressed: busy ? null : () => _addFilterPattern(filter),
                      icon: const Icon(Icons.add),
                    ),
                  ),
                  onChanged: (_) {
                    if (_invalidFilterPattern) {
                      setState(() => _invalidFilterPattern = false);
                    }
                  },
                  onSubmitted: (_) => _addFilterPattern(filter),
                ),
                const SizedBox(height: 8),
                Text(l10n.domainFilterPatternHint, style: textTheme.bodySmall),
                if (Platform.isLinux) ...[
                  const SizedBox(height: 8),
                  Text(l10n.domainFilterLinuxTun, style: textTheme.bodySmall),
                ],
                if (filter.patterns.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final pattern in filter.patterns)
                        InputChip(
                          label: Text(pattern),
                          onDeleted: busy
                              ? null
                              : () => _applyDomainFilter(
                                  filter.copyWith(
                                    patterns: filter.patterns.where(
                                      (entry) => entry != pattern,
                                    ),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _addFilterPattern(DomainFilterSettings filter) async {
    final input = _domainFilterController.text;
    if (input.trim().isEmpty) return;
    try {
      final next = filter.copyWith(patterns: [...filter.patterns, input]);
      if (await _applyDomainFilter(next) && mounted) {
        _domainFilterController.clear();
      }
    } on FormatException {
      setState(() => _invalidFilterPattern = true);
    }
  }

  Future<bool> _applyDomainFilter(DomainFilterSettings filter) async {
    if (_isApplyingDomainFilter) return false;
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final app = context.read<AppStateProvider>();
    setState(() => _isApplyingDomainFilter = true);
    try {
      await app.setDomainFilter(filter);
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is UnsupportedError
                  ? l10n.domainFilterLinuxTun
                  : l10n.domainFilterSaveFailed,
            ),
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _isApplyingDomainFilter = false);
    }
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    IconData icon,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUwpInfoCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final l10n = AppLocalizations.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.tertiaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.tertiary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colorScheme.tertiary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.info_outline,
                  color: colorScheme.tertiary,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                l10n?.aboutUwpLoopback ?? 'About UWP Loopback',
                style: textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colorScheme.tertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            l10n?.uwpLoopbackExplain ?? 'Windows UWP apps (like Microsoft Edge, Microsoft Store) cannot access local proxy by default. After enabling UWP loopback exemption, these apps can access network through local proxy.',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.warning_amber_outlined,
                  size: 18,
                  color: colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n?.requiresAdmin ??
                        'This operation requires administrator privileges',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Applies the system proxy and reports a rejection instead of leaving the
  /// switch in a state the platform never reached.
  Future<void> _applySystemProxy(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final l10n = AppLocalizations.of(context);
    final provider = context.read<NetworkSettingsProvider>();

    setState(() => _isApplyingProxy = true);
    try {
      await provider.setSystemProxy(value);
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${l10n?.systemProxy ?? 'System Proxy'}: '
            '${l10n?.failed ?? 'Failed'} ($e)',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: errorColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      );
    } finally {
      if (mounted) setState(() => _isApplyingProxy = false);
    }
  }

  Future<void> _applyTun(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    final errorColor = Theme.of(context).colorScheme.error;
    final l10n = AppLocalizations.of(context);
    final provider = context.read<NetworkSettingsProvider>();

    setState(() => _isApplyingTun = true);
    try {
      if (Platform.isAndroid || PlatformUtils.isOHOS) {
        final app = context.read<AppStateProvider>();
        if (value) {
          final started = await app.startService();
          if (Platform.isAndroid && !started && app.serviceError == null) {
            return;
          }
        } else {
          await app.stopService();
        }
        if (app.isServiceRunning != value || provider.tunEnabled != value) {
          throw StateError(app.serviceError ?? 'VPN state change failed');
        }
      } else {
        await provider.setTunEnabled(value);
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text('${l10n?.tunMode ?? 'TUN Mode'}: $e'),
          behavior: SnackBarBehavior.floating,
          backgroundColor: errorColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          action:
              value && PlatformProxyService.instance.windowsElevationRequired
              ? SnackBarAction(
                  label: 'Restart as administrator',
                  onPressed: () async {
                    try {
                      await PlatformProxyService.instance
                          .relaunchAsAdministrator();
                    } on PlatformException catch (error) {
                      if (!mounted) return;
                      messenger.showSnackBar(
                        SnackBar(content: Text(error.message ?? error.code)),
                      );
                    }
                  },
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => _isApplyingTun = false);
    }
  }
}
