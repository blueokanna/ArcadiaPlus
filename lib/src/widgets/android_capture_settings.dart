import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../providers/app_state_provider.dart';
import '../providers/dns_settings_provider.dart';
import '../services/storage_service.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import 'expressive_segmented_control.dart';
import 'network_capture_panel.dart';

class AndroidCaptureSettings extends StatefulWidget {
  const AndroidCaptureSettings({
    super.key,
    required this.busy,
    required this.root,
  });
  final bool busy, root;

  @override
  State<AndroidCaptureSettings> createState() => _AndroidCaptureSettingsState();
}

class _AndroidCaptureSettingsState extends State<AndroidCaptureSettings> {
  bool _applying = false;
  bool _expanded = false;

  Future<void> _select(TunDnsMode mode) async {
    final dns = context.read<DnsSettingsProvider>();
    final app = context.read<AppStateProvider>();
    if (_applying ||
        widget.busy ||
        widget.root ||
        dns.isLoading ||
        dns.isSaving ||
        mode == dns.settings.effectiveTunDnsMode) {
      return;
    }
    setState(() => _applying = true);
    String? error;
    try {
      await dns.setTunDnsMode(mode);
      error = dns.saveError;
      if (error == null && app.isServiceRunning && (!mounted || !widget.root)) {
        await app.restartService();
        error = app.serviceError;
      }
    } catch (e) {
      error = e.toString();
    } finally {
      if (mounted) {
        setState(() => _applying = false);
        if (error != null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error)));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dns = context.watch<DnsSettingsProvider>();
    final selected = dns.settings.effectiveTunDnsMode;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    final strict = dns.requireEncryptedDns;
    final running = context.select<AppStateProvider, bool>(
      (app) => app.isServiceRunning,
    );
    final disabled =
        widget.busy ||
        dns.isLoading ||
        dns.isSaving ||
        widget.root ||
        _applying;
    final duration = AppMotion.duration(context);
    final body = theme.textTheme.bodyMedium?.copyWith(
      color: c.onSurfaceVariant,
    );
    bool allowed(TunDnsMode mode) =>
        !strict || mode == TunDnsMode.native || mode == TunDnsMode.hijack;
    final descriptions = <TunDnsMode, String>{
      TunDnsMode.auto: zh ? '仅接管 UDP 53 地址查询。其他记录及 TCP 由原目标处理。' : 'Intercept UDP address queries on port 53. Other records and TCP go to the original destination.',
      TunDnsMode.disabled: zh
          ? '沿用 Android 网络提供的 DNS。查询可能以明文发送。'
          : 'Use Android network DNS. Queries may travel in plaintext.',
      TunDnsMode.native: zh ? '接管 UDP 和 TCP 53，使用内核解析真实地址和其他记录，不分配 Fake-IP。' : 'Resolve real addresses and other records through Corduit on UDP and TCP 53. No Fake-IP allocation.',
      TunDnsMode.hijack: zh
          ? '接管 UDP 和 TCP 53，按 DNS 设置返回真实地址或 Fake-IP，不支持的记录返回 NOTIMP。'
          : 'Capture UDP and TCP 53 using the configured address mode. Unsupported records return NOTIMP.',
    };
    return NetworkCapturePanel(
      title: widget.root ? (zh ? 'Root 透明代理' : 'Root capture') : 'Android VPN',
      description: widget.root
          ? (zh
                ? '切回 Android VPN 后可调整 DNS 接管模式。'
                : 'Switch back to Android VPN to configure DNS interception.')
          : (zh ? '随代理自动启停' : 'Starts and stops with the proxy'),
      icon: widget.root ? Icons.route_rounded : Icons.vpn_lock_rounded,
      active: running && !widget.busy,
      child: widget.root
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  container: true,
                  expanded: _expanded,
                  button: true,
                  child: InkWell(
                    borderRadius: AppShapes.large,
                    onTap: () => setState(() => _expanded = !_expanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        spacing: 12,
                        children: [
                          Icon(Icons.layers_rounded, color: c.primary),
                          Expanded(
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 10,
                              runSpacing: 4,
                              children: [
                                Text(
                                  zh ? '网络堆栈' : 'Network stack',
                                  style: theme.textTheme.titleSmall,
                                ),
                                Text(
                                  'SolidTCP',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: c.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AnimatedRotation(
                            turns: _expanded ? .5 : 0,
                            duration: duration,
                            curve: AppMotion.standardCurve,
                            child: const Icon(Icons.expand_more_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                AppMotion.resize(
                  context,
                  alignment: AlignmentDirectional.topStart,
                  child: _expanded
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            zh
                                ? 'Corduit 使用 SolidTCP 处理 IPv4 和 IPv6 的 TCP、UDP 与 DNS 流量。'
                                : 'Corduit uses SolidTCP for TCP, UDP and DNS over IPv4 and IPv6.',
                            style: body,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                const Divider(height: 24),
                Row(
                  spacing: 10,
                  children: [
                    Icon(
                      strict
                          ? Icons.enhanced_encryption_rounded
                          : Icons.dns_rounded,
                      color: c.primary,
                    ),
                    Expanded(
                      child: Text(
                        zh ? 'DNS 接管模式' : 'DNS interception',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    if (strict)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: c.tertiaryContainer,
                          borderRadius: AppShapes.large,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          child: Text(
                            zh ? '严格' : 'Strict',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: c.onTertiaryContainer,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                ExpressiveSegmentedControl<TunDnsMode>(
                  selected: selected,
                  pending: dns.isSaving || _applying,
                  segments: [
                    for (final mode in TunDnsMode.values)
                      ButtonSegment(
                        value: mode,
                        enabled: allowed(mode),
                        icon: Icon(
                          !allowed(mode)
                              ? Icons.lock_outline_rounded
                              : selected == mode
                              ? Icons.check_rounded
                              : switch (mode) {
                                  TunDnsMode.native => Icons.language_rounded,
                                  TunDnsMode.hijack => Icons.alt_route_rounded,
                                  TunDnsMode.auto =>
                                    Icons.auto_awesome_outlined,
                                  TunDnsMode.disabled => Icons.block_rounded,
                                },
                          size: 18,
                        ),
                        label: Text(
                          '${mode.name[0].toUpperCase()}${mode.name.substring(1)}',
                        ),
                        tooltip: allowed(mode)
                            ? descriptions[mode]
                            : (zh
                                  ? '严格 DNS 已锁定此选项'
                                  : 'Unavailable with strict DNS'),
                      ),
                  ],
                  onChanged: disabled ? null : _select,
                ),
                const SizedBox(height: 12),
                if (duration == Duration.zero)
                  Text(descriptions[selected]!, style: body)
                else
                  AppMotion.resize(
                    context,
                    alignment: AlignmentDirectional.topStart,
                    child: AnimatedSwitcher(
                      duration: AppMotion.duration(context, AppMotion.short),
                      child: Align(
                        key: ValueKey(selected),
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(descriptions[selected]!, style: body),
                      ),
                    ),
                  ),
                if (running)
                  Text(
                    zh ? '更改模式将重新建立 VPN。' : 'Changing mode reconnects the VPN.',
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
    );
  }
}
