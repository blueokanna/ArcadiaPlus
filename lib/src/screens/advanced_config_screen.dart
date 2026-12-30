import '../widgets/page_insets.dart';
import '../utils/settings_feedback.dart';

import 'package:arcadia_expressive/material.dart';

import '../widgets/adaptive_dialog.dart';

import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/utils/navigation.dart';
import 'package:arcadiaplus/src/widgets/adaptive_list_tile.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';

class AdvancedConfigScreen extends StatefulWidget {
  const AdvancedConfigScreen({super.key});

  @override
  State<AdvancedConfigScreen> createState() => _AdvancedConfigScreenState();
}

class _AdvancedConfigScreenState extends State<AdvancedConfigScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PlatformProxyService.instance.refreshRootCapability();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final platform = PlatformProxyService.instance;
    if (state == AppLifecycleState.resumed &&
        platform.rootCapabilityReady &&
        !platform.rootSwitching &&
        ModalRoute.of(context)?.isCurrent == true) {
      platform.refreshRootCapability();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    return Consumer<GeneralSettingsProvider>(
      builder: (context, settings, child) {
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n?.advancedConfig ?? 'Advanced Config'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => popOrGoSettings(context),
            ),
          ),
          body: ListView(
            padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
            children: [
              // TCP 设置
              _buildSectionHeader(
                context,
                l10n?.tcpSettings ?? 'TCP Settings',
                Icons.cable_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.tcpKeepAlive ?? 'TCP Keep-Alive'),
                      subtitle: Text(
                        '${settings.tcpKeepAliveInterval} ${l10n?.seconds ?? "s"}',
                      ),
                      leading: Icon(
                        Icons.timer_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showNumberDialog(
                        context,
                        l10n?.tcpKeepAliveInterval ?? 'TCP Keep-Alive Interval',
                        settings.tcpKeepAliveInterval,
                        settings.setTcpKeepAliveInterval,
                        suffix: l10n?.seconds ?? 's',
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.tcpConcurrent ?? 'TCP Concurrent'),
                      subtitle: Text(
                        l10n?.tcpConcurrentDesc ??
                            'Enable TCP concurrent connections',
                      ),
                      leading: Icon(
                        Icons.multiple_stop_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: Switch(
                        value: settings.tcpConcurrent,
                        onChanged: (v) =>
                            saveSetting(context, settings.setTcpConcurrent(v)),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 测速设置
              _buildSectionHeader(
                context,
                l10n?.speedTestSettings ?? 'Speed Test Settings',
                Icons.speed_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.speedTestUrl ?? 'Speed Test URL'),
                      subtitle: Text(
                        settings.speedTestUrl,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      leading: Icon(
                        Icons.link_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showTextDialog(
                        context,
                        l10n?.speedTestUrl ?? 'Speed Test URL',
                        settings.speedTestUrl,
                        settings.setSpeedTestUrl,
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(
                        l10n?.speedCustomServer ?? 'Custom LibreSpeed server',
                      ),
                      subtitle: Text(
                        settings.networkSpeedServer.isEmpty
                            ? l10n?.speedCustomHint ?? 'HTTPS backend URL. Leave blank for public nodes.'
                            : settings.networkSpeedServer,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      leading: Icon(
                        Icons.dns_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showTextDialog(
                        context,
                        l10n?.speedCustomServer ?? 'Custom LibreSpeed server',
                        settings.networkSpeedServer,
                        settings.setNetworkSpeedServer,
                        hint: 'https://speed.example.net/backend/',
                        invalid: l10n?.speedInvalidServer,
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.unifiedDelay ?? 'Unified Delay'),
                      subtitle: Text(
                        l10n?.unifiedDelayDesc ??
                            'Use unified delay calculation',
                      ),
                      leading: Icon(
                        Icons.sync_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: Switch(
                        value: settings.unifiedDelay,
                        onChanged: (v) =>
                            saveSetting(context, settings.setUnifiedDelay(v)),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 进程相关
              _buildSectionHeader(
                context,
                l10n?.processRelated ?? 'Process Related',
                Icons.memory_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.findProcess ?? 'Find Process'),
                      subtitle: Text(
                        l10n?.findProcessDesc ??
                            'Enable process name matching rules',
                      ),
                      leading: Icon(
                        Icons.search_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: Switch(
                        value: settings.findProcess,
                        onChanged: (v) =>
                            saveSetting(context, settings.setFindProcess(v)),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              ListenableBuilder(
                listenable: PlatformProxyService.instance,
                builder: (context, child) {
                  final platform = PlatformProxyService.instance;
                  final reason = platform.rootCapabilityReason;
                  if (platform.rootCleanupPending) {
                    return AdaptiveListTile(
                      leading: const Icon(Icons.warning_amber_rounded),
                      title: Text(
                        l10n?.rootCleanupPending ?? 'Root cleanup incomplete',
                      ),
                      subtitle: Text(
                        reason ?? l10n?.rootCleanupRetry ?? 'Retry cleanup',
                      ),
                      trailing: IconButton(
                        tooltip: l10n?.rootCleanupRetry ?? 'Retry cleanup',
                        icon: const Icon(Icons.refresh),
                        onPressed: platform.rootSwitching
                            ? null
                            : () => context
                                  .read<AppStateProvider>()
                                  .restoreAndroidRootCapture(),
                      ),
                    );
                  }
                  if (!platform.rootCapabilityReady &&
                      !platform.rootBackendRequested) {
                    return const SizedBox.shrink();
                  }
                  return Column(
                    children: [
                      _buildSectionHeader(
                        context,
                        'Root',
                        Icons.admin_panel_settings_outlined,
                      ),
                      Card(
                        elevation: 0,
                        color: colorScheme.surfaceContainerLow,
                        child: AdaptiveListTile(
                          title: Text(
                            '${platform.rootEbpf ? 'eBPF · ' : ''}${l10n?.rootCapture ?? 'Transparent TCP capture'}',
                          ),
                          subtitle: Text(
                            Localizations.localeOf(context).languageCode == 'zh'
                                ? '接管新建的公网 IPv4 TCP 连接，保留 Tailscale 地址和隧道路由。不占用 Android VPN 槽位。'
                                : 'Capture new public IPv4 TCP connections outside Tailscale and tunnel routes. Keeps the Android VPN slot free.',
                          ),
                          leading: Icon(
                            Icons.shield_outlined,
                            color: colorScheme.primary,
                          ),
                          trailing: Switch(
                            value: platform.rootBackendRequested,
                            onChanged: platform.rootSwitching
                                ? null
                                : (value) async {
                                    final app = context
                                        .read<AppStateProvider>();
                                    final success = await app
                                        .setRootBackendEnabled(value);
                                    if (!success && context.mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            app.serviceError ??
                                                platform.rootCapabilityReason ??
                                                platform.lastTunError ??
                                                'Could not switch Android capture mode.',
                                          ),
                                        ),
                                      );
                                    }
                                  },
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  );
                },
              ),

              // 规则诊断
              _buildSectionHeader(
                context,
                l10n?.rulesTitle ?? 'Rules',
                Icons.rule_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.rulesOpen ?? 'Rule diagnostics'),
                      subtitle: Text(
                        l10n?.rulesOpenDesc ??
                            'Per-rule hit counts and rule set status',
                      ),
                      leading: Icon(
                        Icons.rule_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/rules'),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 信息卡片
              _buildInfoCard(context, l10n),

              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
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
          Text(
            title,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context, AppLocalizations? l10n) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.primary.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(Icons.info_outline, color: colorScheme.primary),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n?.info ?? 'Tip',
                  style: textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n?.restartServiceDesc ??
                      'Changes require service restart to take effect',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showNumberDialog(
    BuildContext context,
    String title,
    int currentValue,
    Future<void> Function(int) onSave, {
    String? suffix,
  }) {
    final controller = TextEditingController(text: currentValue.toString());
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    AdaptiveDialog.show(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest,
            suffixText: suffix,
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final value = int.tryParse(controller.text);
              if (value != null && value > 0) {
                if (await saveSetting(context, onSave(value)) &&
                    context.mounted &&
                    ModalRoute.isCurrentOf(context) == true) {
                  Navigator.pop(context);
                }
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      l10n?.validPortHint ?? 'Please enter a valid number',
                    ),
                  ),
                );
              }
            },
            child: Text(l10n?.save ?? 'Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _showTextDialog(
    BuildContext context,
    String title,
    String currentValue,
    Future<void> Function(String) onSave, {
    String? hint,
    String? invalid,
  }) async {
    var draft = currentValue;
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    await AdaptiveDialog.show(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: currentValue,
          onChanged: (value) => draft = value,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest,
            hintText: hint,
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final request = () async {
                try {
                  await onSave(draft);
                } on FormatException {
                  if (invalid == null) rethrow;
                  throw FormatException(invalid);
                }
              }();
              if (await saveSetting(context, request) &&
                  context.mounted &&
                  ModalRoute.isCurrentOf(context) == true) {
                Navigator.pop(context);
              }
            },
            child: Text(l10n?.save ?? 'Save'),
          ),
        ],
      ),
    );
  }
}
