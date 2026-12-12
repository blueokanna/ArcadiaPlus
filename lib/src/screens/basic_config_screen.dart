import '../widgets/page_insets.dart';

import 'package:arcadiaplus/src/theme/app_typography.dart';
import 'package:arcadia_expressive/material.dart';

import '../widgets/adaptive_dialog.dart';

import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/providers/general_settings_provider.dart';
import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/services/platform_proxy_service.dart';
import 'package:arcadiaplus/src/utils/navigation.dart';

import '../utils/settings_feedback.dart';

import 'package:arcadiaplus/src/widgets/adaptive_list_tile.dart';
import 'package:arcadiaplus/src/widgets/settings_choice_tile.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';

class BasicConfigScreen extends StatefulWidget {
  const BasicConfigScreen({super.key});

  @override
  State<BasicConfigScreen> createState() => _BasicConfigScreenState();
}

class _BasicConfigScreenState extends State<BasicConfigScreen> {
  bool _savingMode = false;
  int _modeReset = 0;
  int _logReset = 0;
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final appState = context.read<AppStateProvider>();
    final mode = context.select<AppStateProvider, ProxyMode>(
      (state) => RoutingModes.restore(state.proxyMode),
    );

    return Consumer<GeneralSettingsProvider>(
      builder: (context, settings, child) {
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n?.basicConfig ?? 'Basic Config'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => popOrGoSettings(context),
            ),
          ),
          body: ListView(
            padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
            children: [
              // 端口设置
              _buildSectionHeader(
                context,
                l10n?.portSettings ?? 'Port Settings',
                Icons.settings_ethernet_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.httpPort ?? 'HTTP Port'),
                      subtitle: Text('${settings.httpPort}'),
                      leading: Icon(
                        Icons.http_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showPortDialog(
                        context,
                        l10n?.httpPort ?? 'HTTP Port',
                        settings.httpPort,
                        (v) => settings.setHttpPort(v),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.socksPort ?? 'SOCKS Port'),
                      subtitle: Text('${settings.socksPort}'),
                      leading: Icon(
                        Icons.security_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showPortDialog(
                        context,
                        l10n?.socksPort ?? 'SOCKS Port',
                        settings.socksPort,
                        (v) => settings.setSocksPort(v),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.mixedPort ?? 'Mixed Port'),
                      subtitle: Text('${settings.mixedPort}'),
                      leading: Icon(
                        Icons.merge_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showPortDialog(
                        context,
                        l10n?.mixedPort ?? 'Mixed Port',
                        settings.mixedPort,
                        (v) => settings.setMixedPort(v),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 代理模式
              _buildSectionHeader(
                context,
                l10n?.proxyMode ?? 'Proxy Mode',
                Icons.route_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    SettingsChoiceTile(
                      compact: true,
                      title: Text(l10n?.mode ?? 'Mode'),
                      subtitle: Text(_getModeText(mode.name, l10n)),
                      leading: Icon(
                        Icons.swap_horiz_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: DropdownMenu<String>(
                        key: ValueKey(('mode', _modeReset)),
                        enabled: !_savingMode,
                        initialSelection: mode.name,
                        width: 120,
                        inputDecorationTheme: InputDecorationTheme(
                          isDense: true,
                          filled: true,
                          fillColor: colorScheme.surfaceContainerHighest,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          constraints: const BoxConstraints(minHeight: 48),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        requestFocusOnTap: false,

                        dropdownMenuEntries: [
                          DropdownMenuEntry(
                            value: 'rule',
                            label: l10n?.ruleMode ?? 'Rule',
                          ),
                          DropdownMenuEntry(
                            value: 'global',
                            label: l10n?.globalProxy ?? 'Global',
                          ),
                          if (RoutingModes.available().contains(
                            ProxyMode.direct,
                          ))
                            DropdownMenuEntry(
                              value: 'direct',
                              label: l10n?.direct ?? 'Direct',
                            ),
                        ],
                        onSelected: (value) async {
                          if (value == null || _savingMode) return;
                          final messenger = ScaffoldMessenger.of(context);
                          final mode = ProxyMode.values.byName(value);
                          setState(() => _savingMode = true);
                          final applied = await appState.setProxyMode(mode);
                          if (!mounted) return;
                          setState(() {
                            _savingMode = false;
                            if (!applied) _modeReset++;
                          });
                          if (!applied) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${l10n?.failed ?? 'Failed'}: '
                                  '${l10n?.mode ?? 'Mode'} $value',
                                ),
                                behavior: SnackBarBehavior.floating,
                                backgroundColor: colorScheme.error,
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    SettingsChoiceTile(
                      compact: true,
                      title: Text(l10n?.logLevel ?? 'Log Level'),
                      subtitle: Text(settings.logLevel.toUpperCase()),
                      leading: Icon(
                        Icons.description_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: DropdownMenu<String>(
                        key: ValueKey(('log', _logReset)),
                        initialSelection: settings.logLevel,
                        width: 120,
                        inputDecorationTheme: InputDecorationTheme(
                          isDense: true,
                          filled: true,
                          fillColor: colorScheme.surfaceContainerHighest,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          constraints: const BoxConstraints(minHeight: 48),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(16),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        requestFocusOnTap: false,

                        dropdownMenuEntries: const [
                          DropdownMenuEntry(value: 'silent', label: 'SILENT'),
                          DropdownMenuEntry(value: 'error', label: 'ERROR'),
                          DropdownMenuEntry(value: 'warn', label: 'WARN'),
                          DropdownMenuEntry(value: 'info', label: 'INFO'),
                          DropdownMenuEntry(value: 'debug', label: 'DEBUG'),
                          DropdownMenuEntry(value: 'trace', label: 'TRACE'),
                        ],
                        onSelected: (v) async {
                          if (v == null) return;
                          final messenger = ScaffoldMessenger.of(context);
                          if (!await saveSetting(
                            context,
                            settings.setLogLevel(v),
                          )) {
                            if (mounted) setState(() => _logReset++);
                            return;
                          }
                          if (await appState.applyLogLevel(v)) return;
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                '${l10n?.failed ?? 'Failed'}: '
                                '${l10n?.logLevel ?? 'Log Level'} $v',
                              ),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: colorScheme.error,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 网络设置
              _buildSectionHeader(
                context,
                l10n?.networkSettings ?? 'Network Settings',
                Icons.wifi_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(l10n?.ipv6 ?? 'IPv6'),
                      subtitle: Text(
                        l10n?.ipv6Support ?? 'Enable IPv6 support',
                      ),
                      leading: Icon(
                        Icons.six_k_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: Switch(
                        value: settings.ipv6,
                        onChanged: (v) =>
                            saveSetting(context, settings.setIpv6(v)),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.allowLan ?? 'Allow LAN'),
                      subtitle: Text(
                        settings.allowLan
                            ? (l10n?.allowLanEnabled ??
                                  'Enabled - Other devices can connect')
                            : (l10n?.allowLanDisabled ??
                                  'Disabled - Local only'),
                      ),
                      leading: Icon(
                        Icons.lan_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: Switch(
                        value: settings.allowLan,
                        onChanged: (v) =>
                            saveSetting(context, settings.setAllowLan(v)),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.bindAddress ?? 'Bind Address'),
                      subtitle: Text(
                        _getBindAddressDescription(
                          settings.bindAddress,
                          settings.allowLan,
                          settings.ipv6,
                          l10n,
                        ),
                      ),
                      leading: Icon(
                        Icons.location_on_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.info_outline),
                      onTap: () =>
                          _showBindAddressInfo(context, settings, l10n),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // 外部控制
              _buildSectionHeader(
                context,
                l10n?.externalControl ?? 'External Control',
                Icons.api_outlined,
              ),
              Card(
                elevation: 0,
                color: colorScheme.surfaceContainerLow,
                child: Column(
                  children: [
                    AdaptiveListTile(
                      title: Text(
                        l10n?.externalController ?? 'External Controller',
                      ),
                      subtitle: Text(
                        settings.externalController ??
                            (l10n?.notSet ?? 'Not set'),
                      ),
                      leading: Icon(
                        Icons.settings_remote_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showTextDialog(
                        context,
                        l10n?.externalController ?? 'External Controller',
                        settings.externalController ?? '',
                        (v) => settings.setExternalController(
                          v.isEmpty ? null : v,
                        ),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.externalUi ?? 'External UI'),
                      subtitle: Text(
                        settings.externalUi ?? (l10n?.notSet ?? 'Not set'),
                      ),
                      leading: Icon(
                        Icons.web_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showTextDialog(
                        context,
                        l10n?.externalUi ?? 'External UI',
                        settings.externalUi ?? '',
                        (v) => settings.setExternalUi(v.isEmpty ? null : v),
                      ),
                    ),
                    const Divider(height: 1, indent: 16, endIndent: 16),
                    AdaptiveListTile(
                      title: Text(l10n?.secret ?? 'Secret'),
                      subtitle: Text(
                        settings.secret != null
                            ? '••••••••'
                            : (l10n?.notSet ?? 'Not set'),
                      ),
                      leading: Icon(
                        Icons.key_outlined,
                        color: colorScheme.primary,
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _showTextDialog(
                        context,
                        l10n?.secret ?? 'Secret',
                        settings.secret ?? '',
                        (v) => settings.setSecret(v.isEmpty ? null : v),
                        obscure: true,
                      ),
                    ),
                  ],
                ),
              ),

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

  String _getModeText(String mode, AppLocalizations? l10n) {
    switch (mode) {
      case 'rule':
        return l10n?.ruleModeName ?? 'Rule Mode';
      case 'global':
        return l10n?.globalModeName ?? 'Global Mode';
      case 'direct':
        return l10n?.directModeName ?? 'Direct Mode';
      default:
        return mode;
    }
  }

  String _getBindAddressDescription(
    String bindAddress,
    bool allowLan,
    bool ipv6,
    AppLocalizations? l10n,
  ) {
    if (bindAddress == '0.0.0.0') {
      return '0.0.0.0 (${l10n?.allIpv4Interfaces ?? "All IPv4 interfaces"})';
    } else if (bindAddress == '::') {
      return ':: (${l10n?.allIpv6Interfaces ?? "All IPv6 interfaces"})';
    } else if (bindAddress == '127.0.0.1') {
      return '127.0.0.1 (${l10n?.localhostIpv4 ?? "Localhost IPv4 only"})';
    } else if (bindAddress == '::1') {
      return '::1 (${l10n?.localhostIpv6 ?? "Localhost IPv6 only"})';
    }
    return bindAddress;
  }

  void _showBindAddressInfo(
    BuildContext context,
    GeneralSettingsProvider settings,
    AppLocalizations? l10n,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    AdaptiveDialog.show(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.info_outline, color: colorScheme.primary),
            const SizedBox(width: 12),
            Text(l10n?.bindAddressInfo ?? 'Bind Address Info'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildInfoRow(
              context,
              l10n?.currentAddress ?? 'Current Address',
              settings.bindAddress,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n?.bindAddressAutoDesc ??
                        'Bind address is automatically determined by:',
                    style: textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _buildInfoRow(
                    context,
                    l10n?.allowLan ?? 'Allow LAN',
                    settings.allowLan
                        ? (l10n?.yes ?? 'Yes')
                        : (l10n?.no ?? 'No'),
                  ),
                  _buildInfoRow(
                    context,
                    l10n?.ipv6 ?? 'IPv6',
                    settings.ipv6 ? (l10n?.yes ?? 'Yes') : (l10n?.no ?? 'No'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              l10n?.addressTable ?? 'Address Table:',
              style: textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            _buildAddressTable(context, l10n),
          ],
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n?.understand ?? 'Understand'),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(BuildContext context, String label, String value) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: textTheme.bodyMedium),
          Text(
            value,
            style: textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.primary,
              fontFamily: AppTypography.codeFamily,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddressTable(BuildContext context, AppLocalizations? l10n) {
    final colorScheme = Theme.of(context).colorScheme;

    return Table(
      border: TableBorder.all(
        color: colorScheme.outlineVariant,
        borderRadius: BorderRadius.circular(8),
      ),
      children: [
        TableRow(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
          ),
          children: [
            _buildTableCell(context, l10n?.lan ?? 'LAN', isHeader: true),
            _buildTableCell(context, l10n?.ipv6 ?? 'IPv6', isHeader: true),
            _buildTableCell(
              context,
              l10n?.bindAddress ?? 'Address',
              isHeader: true,
            ),
          ],
        ),
        TableRow(
          children: [
            _buildTableCell(context, l10n?.no ?? 'No'),
            _buildTableCell(context, l10n?.no ?? 'No'),
            _buildTableCell(context, '127.0.0.1', isMono: true),
          ],
        ),
        TableRow(
          children: [
            _buildTableCell(context, l10n?.no ?? 'No'),
            _buildTableCell(context, l10n?.yes ?? 'Yes'),
            _buildTableCell(context, '::1', isMono: true),
          ],
        ),
        TableRow(
          children: [
            _buildTableCell(context, l10n?.yes ?? 'Yes'),
            _buildTableCell(context, l10n?.no ?? 'No'),
            _buildTableCell(context, '0.0.0.0', isMono: true),
          ],
        ),
        TableRow(
          children: [
            _buildTableCell(context, l10n?.yes ?? 'Yes'),
            _buildTableCell(context, l10n?.yes ?? 'Yes'),
            _buildTableCell(context, '::', isMono: true),
          ],
        ),
      ],
    );
  }

  Widget _buildTableCell(
    BuildContext context,
    String text, {
    bool isHeader = false,
    bool isMono = false,
  }) {
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.all(8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: textTheme.bodySmall?.copyWith(
          fontWeight: isHeader ? FontWeight.w600 : null,
          fontFamily: isMono ? AppTypography.codeFamily : null,
        ),
      ),
    );
  }

  void _showPortDialog(
    BuildContext context,
    String title,
    int currentValue,
    Future<void> Function(int) onSave,
  ) {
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
            hintText: '1-65535',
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
              final port = int.tryParse(controller.text);
              if (port != null && port > 0 && port <= 65535) {
                if (await saveSetting(context, onSave(port)) &&
                    context.mounted &&
                    ModalRoute.isCurrentOf(context) == true) {
                  Navigator.pop(context);
                }
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      l10n?.validPortHint ??
                          'Please enter a valid port (1-65535)',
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

  void _showTextDialog(
    BuildContext context,
    String title,
    String currentValue,
    Future<void> Function(String) onSave, {
    bool obscure = false,
  }) {
    final controller = TextEditingController(text: currentValue);
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);

    AdaptiveDialog.show(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          obscureText: obscure,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest,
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
              if (await saveSetting(context, onSave(controller.text)) &&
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
