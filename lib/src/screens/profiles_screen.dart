import '../theme/app_motion.dart';
import '../widgets/fluid_page.dart';
import '../widgets/adaptive_dialog.dart';
import '../widgets/expressive_shape.dart';

import 'package:arcadiaplus/src/widgets/app_bottom_sheet.dart';

import '../widgets/page_insets.dart';
import '../widgets/page_menu.dart';

import '../services/profile_document.dart';
import '../services/subscription_content.dart';
import '../services/subscription_transports.dart';
import '../services/profile_qr.dart';
import '../services/profile_download.dart';
import 'profile_qr_screen.dart';
import '../services/profile_policy.dart';
import '../services/profile_worker.dart';
import '../services/native_core_service.dart';
import '../widgets/profile_webdav_dialog.dart';
import '../widgets/profile_import_sheet.dart';
import '../widgets/profile_order_sheet.dart';
import '../widgets/custom_node_editor.dart';
import '../widgets/manual_nodes_sheet.dart';
import '../services/custom_node.dart';

import 'package:flutter/foundation.dart' show compute;

import '../providers/layout_preferences.dart';
import '../widgets/profile_copy_dialog.dart';
import '../widgets/rule_import_menu.dart';
import '../rust/api.dart' as native;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/providers/profiles_provider.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';

class ProfilesScreen extends StatefulWidget {
  const ProfilesScreen({super.key});

  @override
  State<ProfilesScreen> createState() => _ProfilesScreenState();
}

class _ProfilesScreenState extends State<ProfilesScreen> {
  @override
  void initState() {
    super.initState();
    // Load profiles on init
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<ProfilesProvider>().loadProfiles();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Consumer<ProfilesProvider>(
      builder: (context, profilesProvider, child) {
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n?.profiles ?? 'Profiles'),
            actions: [
              if (profilesProvider.profiles.length > 1)
                IconButton(
                  key: const ValueKey('profile-order'),
                  icon: const Icon(Icons.sort_rounded),
                  tooltip: _zh ? '配置排序' : 'Reorder profiles',
                  onPressed: () => showAppBottomSheet<bool>(
                    context: context,
                    enableDrag: false,
                    builder: (_) => ProfileOrderSheet(
                      profiles: profilesProvider.profiles,
                      activeId: profilesProvider.activeProfileId,
                      save: profilesProvider.saveProfileOrder,
                    ),
                  ),
                ),
              if (profilesProvider.isLoading)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              IconButton(
                icon: const Icon(Icons.tune_rounded),
                tooltip: _zh ? '自定义节点' : 'Custom nodes',
                onPressed: profilesProvider.isLoading
                    ? null
                    : () => _addCustomNodes(context),
              ),
            ],
          ),
          body: profilesProvider.profiles.isEmpty
              ? _buildEmptyState(context, l10n, profilesProvider.isLoading)
              : Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1120),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final columns =
                            constraints.maxWidth >= 840 &&
                                MediaQuery.textScalerOf(context).scale(14) <= 20
                            ? 2
                            : 1;
                        return ListView.builder(
                          padding: PageInsets.scroll(
                            context,
                            const EdgeInsets.fromLTRB(20, 20, 20, 96),
                          ),
                          itemCount:
                              (profilesProvider.profiles.length / columns)
                                  .ceil(),
                          itemBuilder: (context, row) => MotionSection(
                            index: row,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (
                                  var column = 0;
                                  column < columns;
                                  column++
                                ) ...[
                                  if (column > 0) const SizedBox(width: 16),
                                  Expanded(
                                    child:
                                        row * columns + column <
                                            profilesProvider.profiles.length
                                        ? _buildProfileCard(
                                            context,
                                            profilesProvider.profiles[row *
                                                    columns +
                                                column],
                                            profilesProvider,
                                            l10n,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
          floatingActionButton: Padding(
            padding: EdgeInsets.only(bottom: PageInsets.bottomOf(context)),
            child: FloatingActionButton.extended(
              onPressed: profilesProvider.isLoading
                  ? null
                  : () => _showAddProfileDialog(context),
              icon: const Icon(Icons.add),
              label: Text(l10n?.addProfile ?? 'Add Profile'),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    AppLocalizations? l10n,
    bool loading,
  ) {
    return FluidEmptyState(
      icon: Icons.folder_off_outlined,
      title: l10n?.noProfiles ?? 'No profiles',
      message: l10n?.addProfileHint ?? 'Tap + to add a configuration profile',
      action: OutlinedButton.icon(
        onPressed: loading ? null : () => _addCustomNodes(context),
        icon: const Icon(Icons.hub_outlined),
        label: Text(_zh ? '新建本地节点配置' : 'Create local node profile'),
      ),
    );
  }

  Widget _buildProfileCard(
    BuildContext context,
    ProfileConfig profile,
    ProfilesProvider provider,
    AppLocalizations? l10n,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isActive = profile.id == provider.activeProfileId;
    final isManual = profile.type == 'file' && profile.source == 'manual';

    return Card(
      key: ValueKey(profile.id),
      elevation: 0,
      color: isActive
          ? colorScheme.primaryContainer
          : colorScheme.surfaceContainerLow,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: () async {
          final success = await provider.selectProfile(profile.id);
          if (context.mounted) {
            if (!success) {
              // Show error message
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(provider.error ?? 'Failed to select profile'),
                  backgroundColor: Theme.of(context).colorScheme.error,
                  action: SnackBarAction(
                    label: l10n?.close ?? 'Close',
                    textColor: Theme.of(context).colorScheme.onError,
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    },
                  ),
                ),
              );
            } else if (provider.error != null &&
                provider.error!.contains('unavailable')) {
              // Show warning message when profile selected but proxy unavailable
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(provider.error!),
                  backgroundColor: Theme.of(context).colorScheme.tertiary,
                  action: SnackBarAction(
                    label: l10n?.close ?? 'Close',
                    textColor: Theme.of(context).colorScheme.onTertiary,
                    onPressed: () {
                      ScaffoldMessenger.of(context).hideCurrentSnackBar();
                    },
                  ),
                ),
              );
            }
          }
        },
        borderRadius: BorderRadius.circular(28),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  AnimatedExpressiveShape(
                    progress: isActive ? 1 : 0,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: isActive
                            ? colorScheme.primary
                            : colorScheme.surfaceContainerHighest,
                      ),
                      child: Icon(
                        _getProfileTypeIcon(profile.type),
                        color: isActive
                            ? colorScheme.onPrimary
                            : colorScheme.onSurfaceVariant,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          profile.name,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isActive
                                ? colorScheme.onPrimaryContainer
                                : colorScheme.onSurface,
                          ),
                        ),
                        if (profile.lastUpdated != null)
                          Text(
                            '${l10n?.lastUpdated ?? 'Updated'}: ${_formatDate(profile.lastUpdated!)}',
                            style: textTheme.bodySmall?.copyWith(
                              color: isActive
                                  ? colorScheme.onPrimaryContainer.withValues(
                                      alpha: 0.7,
                                    )
                                  : colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  PageMenu(
                    builder: (context, toggle, _) => IconButton(
                      onPressed: toggle,
                      tooltip: MaterialLocalizations.of(context)
                          .showMenuTooltip,
                      icon: Icon(
                        Icons.more_vert,
                        color: isActive
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                    items: [
                      for (final (action, icon, label) in [
                        if (profile.type == 'url' ||
                            profile.providerRevision != 0)
                          (
                            'update',
                            Icons.refresh,
                            l10n?.updateProfile ?? 'Update',
                          ),
                        ('edit', Icons.edit, l10n?.editProfile ?? 'Edit'),
                        (
                          'local-rules',
                          Icons.rule_outlined,
                          _zh ? '自定义规则' : 'Custom rules',
                        ),
                        (
                          'webdav',
                          Icons.cloud_upload_outlined,
                          _zh ? '备份到 WebDAV' : 'Back up to WebDAV',
                        ),
                        if (NativeCoreService.instance.isReady &&
                            native.profileScriptsAvailable())
                          (
                            'wasm',
                            Icons.code,
                            _zh ? '用 WASM 生成副本' : 'Create copy with WASM',
                          ),
                      ])
                        MenuItemButton(
                          onPressed: () =>
                              _handleProfileAction(profile, action, provider),
                          leadingIcon: Icon(icon),
                          child: Text(label),
                        ),
                      const Divider(),
                      MenuItemButton(
                        onPressed: () =>
                            _handleProfileAction(profile, 'delete', provider),
                        style: MenuItemButton.styleFrom(
                          foregroundColor: colorScheme.error,
                        ),
                        leadingIcon: const Icon(Icons.delete),
                        child: Text(l10n?.deleteProfile ?? 'Delete'),
                      ),
                    ],
                  ),
                ],
              ),

              if (isActive || isManual) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (isActive)
                      Chip(
                        avatar: Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: colorScheme.onPrimary,
                        ),
                        label: Text(l10n?.inUse ?? 'In Use'),
                        labelStyle: textTheme.labelMedium?.copyWith(
                          color: colorScheme.onPrimary,
                        ),
                        backgroundColor: colorScheme.primary,
                        side: BorderSide.none,
                      ),
                    if (isManual)
                      TextButton.icon(
                        onPressed: provider.isLoading
                            ? null
                            : () => _handleProfileAction(
                                profile,
                                'nodes',
                                provider,
                              ),
                        icon: const Icon(Icons.hub_outlined),
                        label: Text(_zh ? '管理节点' : 'Manage nodes'),
                      ),
                  ],
                ),
              ],

              // Traffic info if available
              if (profile.usedTraffic != null &&
                  profile.totalTraffic != null) ...[
                const SizedBox(height: 12),
                _buildTrafficProgress(context, profile, isActive),
              ],

              // Expiry info
              if (profile.expiresAt != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      Icons.schedule,
                      size: 14,
                      color: isActive
                          ? colorScheme.onPrimaryContainer.withValues(
                              alpha: 0.7,
                            )
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${l10n?.expiresOn ?? 'Expires'}: ${_formatDate(profile.expiresAt!)}',
                        style: textTheme.bodySmall?.copyWith(
                          color: isActive
                              ? colorScheme.onPrimaryContainer.withValues(
                                  alpha: 0.7,
                                )
                              : colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTrafficProgress(
    BuildContext context,
    ProfileConfig profile,
    bool isActive,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    final used = (profile.usedTraffic ?? 0).clamp(0, 0x7FFFFFFFFFFFFFFF);
    final total = (profile.totalTraffic ?? 0).clamp(0, 0x7FFFFFFFFFFFFFFF);
    // A missing/zero quota does not describe a percentage. Keep the measured
    // bytes visible without inventing a limit or feeding NaN to the painter.
    final progress = total > 0 ? (used / total).clamp(0.0, 1.0) : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            Text(
              _formatTraffic(used),
              style: textTheme.bodySmall?.copyWith(
                color: isActive
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurface,
                fontWeight: FontWeight.w500,
              ),
            ),
            Text(
              total > 0 ? '/ ${_formatTraffic(total)}' : '/ —',
              style: textTheme.bodySmall?.copyWith(
                color: isActive
                    ? colorScheme.onPrimaryContainer.withValues(alpha: 0.7)
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LinearProgressIndicator(
          value: progress,
          backgroundColor: isActive
              ? colorScheme.onPrimaryContainer.withValues(alpha: 0.2)
              : colorScheme.surfaceContainerHighest,
          valueColor: AlwaysStoppedAnimation<Color>(
            progress > 0.9 ? colorScheme.error : colorScheme.primary,
          ),
        ),
      ],
    );
  }

  Future<void> _showAddProfileDialog(BuildContext context) async {
    final layout =
        context.read<LayoutPreferences?>()?.layout(LayoutPage.profileImport) ??
        ViewLayout.automatic;
    final method = await showProfileImportSheet(context, layout);
    if (!context.mounted || method == null) return;
    switch (method) {
      case ProfileImportMethod.url:
        await _showUrlInputDialog(context);
      case ProfileImportMethod.custom:
        await _addCustomNodes(context);
      case ProfileImportMethod.file:
        _handleFileImport();
      case ProfileImportMethod.clipboard:
        _handleClipboardImport();
      case ProfileImportMethod.qr:
        await _scanProfile();
      case ProfileImportMethod.webDav:
        await _webDav();
    }
  }

  Future<void> _addCustomNodes(BuildContext context) async {
    final provider = context.read<ProfilesProvider>();
    final entry = await AdaptiveDialog.show<LocalNodeInput>(
      context: context,
      builder: (_) => CustomNodeEditor(
        onSave: (entry) async {
          final saved = await provider.addProfileFromFile(
            entry.title,
            'manual',
            entry.text,
            review: _reviewPartial,
            login: _vpnLogin,
          );
          if (saved || !mounted) return null;
          return _profileFailure(provider, _zh);
        },
      ),
    );
    if (mounted && entry != null) _importResult(provider, true);
  }

  Future<(String, String)?> _vpnLogin(List<String> servers) async =>
      mounted ? requestOpenVpnLogin(context, servers) : null;

  Future<void> _showUrlInputDialog(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    final zh = _zh;
    final provider = context.read<ProfilesProvider>();
    var url = '';
    var name = '';

    final accepted = await AdaptiveDialog.show<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          scrollable: true,
          title: Text(l10n?.importUrl ?? 'Import from URL'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                onChanged: (value) => name = value.trim(),
                decoration: InputDecoration(
                  labelText: l10n?.profileName ?? 'Profile Name',
                  hintText:
                      l10n?.profileNameHint ?? 'Enter a name for this profile',
                  prefixIcon: const Icon(Icons.label),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                onChanged: (value) => url = value.trim(),
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  labelText: zh ? '订阅地址或节点链接' : 'Subscription URL or node link',
                  hintText: 'https://…   ss://…   vmess://…',
                  prefixIcon: const Icon(Icons.link),
                  border: const OutlineInputBorder(),
                ),
                keyboardType: TextInputType.url,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(l10n?.cancel ?? 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (url.isNotEmpty) Navigator.pop(dialogContext, true);
              },
              child: Text(l10n?.import_ ?? 'Import'),
            ),
          ],
        );
      },
    );
    if (accepted != true || !mounted) return;
    final success = await provider.addProfileFromUrl(
      name.isEmpty ? 'Profile ${provider.profiles.length + 1}' : name,
      url,
      review: _reviewPartial,
      login: _vpnLogin,
    );
    if (mounted) _importResult(provider, success);
  }

  Future<void> _scanProfile() async {
    final provider = context.read<ProfilesProvider>();
    final payload = await Navigator.of(context, rootNavigator: true)
        .push<ProfileQrPayload>(
          MaterialPageRoute(builder: (_) => const ProfileQrScreen()),
        );
    if (!mounted || payload == null) return;

    final zh = _zh;
    final l10n = AppLocalizations.of(context);
    final uri = payload.subscription;
    final defaultName = zh
        ? '配置 ${provider.profiles.length + 1}'
        : 'Profile ${provider.profiles.length + 1}';
    var name = defaultName;
    final confirmed = await AdaptiveDialog.show<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(zh ? '确认导入配置' : 'Confirm profile import'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (uri != null) ...[
              Text(
                zh
                    ? '确认后将连接此订阅服务器。'
                    : 'Importing will connect to this subscription server.',
              ),
              const SizedBox(height: 8),
              SelectableText(
                '${uri.scheme}://${uri.authority}',
                textDirection: TextDirection.ltr,
              ),
            ] else if (payload.providerOrigins.isNotEmpty) ...[
              Text(
                zh
                    ? '确认后将从以下服务器读取节点列表。'
                    : 'Importing will fetch node lists from these servers.',
              ),
              const SizedBox(height: 8),
              SelectableText(
                payload.providerOrigins.join('\n'),
                textDirection: TextDirection.ltr,
              ),
            ] else
              Text(
                zh ? '二维码包含可在本机导入的配置。' : 'The QR code contains a profile that can be imported locally.',
              ),
            const SizedBox(height: 16),
            TextFormField(
              initialValue: defaultName,
              maxLength: 100,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: l10n?.profileName ?? 'Profile name',
              ),
              onChanged: (value) => name = value.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(l10n?.import_ ?? 'Import'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (name.isEmpty) name = defaultName;
    final saved = uri == null
        ? await provider.addProfileFromFile(
            name,
            'qr',
            payload.text,
            review: _reviewPartial,
            login: _vpnLogin,
          )
        : await provider.addProfileFromUrl(
            name,
            uri.toString(),
            review: _reviewPartial,
            login: _vpnLogin,
          );
    if (mounted) _importResult(provider, saved);
  }

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';

  Future<void> _webDav([ProfileConfig? profile]) async {
    final provider = context.read<ProfilesProvider>();
    final result = await AdaptiveDialog.show<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ProfileWebDavDialog(upload: profile),
    );
    if (result == null || !mounted) return;
    if (profile != null) {
      _showSnackBar(_zh ? '配置已备份到 WebDAV' : 'Profile backed up to WebDAV');
      return;
    }
    final saved = await provider.addProfileFromFile(
      'WebDAV ${DateTime.now().millisecondsSinceEpoch}',
      'webdav',
      result,
      review: _reviewPartial,
      login: _vpnLogin,
    );
    if (mounted) _importResult(provider, saved);
  }

  Future<void> _applyModule(
    ProfileConfig profile,
    ProfilesProvider provider,
  ) async {
    final worker = await ProfileWorker.installed();
    if (!mounted) return;
    final unbounded = await AdaptiveDialog.show<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(_zh ? '用 WASM 生成副本' : 'Create copy with WASM'),
        scrollable: true,
        content: Text(
          _zh ? '选择可信的本地 .wasm 模块（默认上限 4 MiB）。模块可读取完整配置，包括凭据和自定义规则。请在保存前检查副本。' : 'Select a trusted local .wasm module (4 MiB by default). It can read the entire profile, including credentials and custom rules. Review the copy before saving.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(_zh ? '取消' : 'Cancel'),
          ),
          if (worker != null)
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(_zh ? '无预算模式…' : 'Unbounded mode…'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(_zh ? '选择模块' : 'Choose module'),
          ),
        ],
      ),
    );
    if (!mounted || unbounded == null) return;
    try {
      final module = await ProfileDocument.pickPolicy(reviewed: unbounded);
      if (module == null || !mounted) return;
      if (unbounded) {
        if (worker == null) return;
        final reviewed = await AdaptiveDialog.show<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(_zh ? '确认已审查本地脚本' : 'Confirm local script review'),
            content: Text(
              _zh
                  ? '本次在独立进程中运行，取消 WASM 指令和线性内存预算。脚本可能死循环或耗尽系统内存。关闭预览会终止进程。仅在已核对脚本内容和来源时继续。'
                  : 'This run uses a separate process without WASM fuel or memory budgets. It can hang or exhaust system memory. Close the preview to stop it. Continue only if you reviewed the code and its origin.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog),
                child: Text(_zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(_zh ? '已审查，运行一次' : 'Reviewed, run once'),
              ),
            ],
          ),
        );
        if (!mounted || reviewed != true) return;
      }
      final source = await StorageService.instance.getProfileConfig(profile.id);
      if (source == null) throw const FormatException('Profile unavailable');
      if (!mounted) return;
      final copy = await AdaptiveDialog.show<(String, String)>(
        context: context,
        builder: (_) => ProfileCopyDialog(
          name: '${profile.name} (WASM)',
          transform: () => ProfilePolicy.preview(
            source: source,
            overrides: profile.ruleOverrides,
            policy: module,
            reviewedWorker: unbounded ? worker : null,
          ),
        ),
      );
      if (copy == null || !mounted) return;
      final saved = await provider.addProfileFromFile(copy.$1, 'wasm', copy.$2);
      if (mounted) _importResult(provider, saved);
    } catch (_) {
      if (mounted) {
        _showSnackBar(
          _zh ? '转换失败，请检查模块大小、接口及输出配置。' : 'Conversion failed. Check the module size, ABI and output profile.',
        );
      }
    } finally {
      worker?.cancel();
    }
  }

  void _importResult(ProfilesProvider provider, bool success) {
    if (!success && provider.importIssue == ImportIssue.cancelled) return;
    _showSnackBar(
      success
          ? _profileSuccess(provider, _zh, refreshed: false)
          : _profileFailure(provider, _zh),
    );
  }

  static String _profileSuccess(
    ProfilesProvider provider,
    bool zh, {
    required bool refreshed,
  }) {
    final String message;
    if (!refreshed) {
      message = zh ? '已导入配置' : 'Profile imported.';
    } else if (provider.error != null) {
      message = zh ? '配置已更新，部分规则集未能刷新，请查看规则诊断' : 'Profile updated. Some rule sets could not refresh. Check rule diagnostics.';
    } else {
      message = zh ? '配置已更新' : 'Profile updated.';
    }
    final count = provider.unverifiedNodes;
    if (count == 0) return message;
    return zh
        ? '$message。原配置中有 $count 个节点跳过 TLS 证书校验，无法验证服务器身份。'
        : '$message $count ${count == 1 ? 'node skips' : 'nodes skip'} TLS certificate verification. Server identity cannot be verified.';
  }

  static String _vlessFailure(int? number, VlessIssue? issue, bool chinese) {
    final (zh, en) = switch (issue) {
      VlessIssue.endpoint => ('服务器地址或端口无效', 'Invalid server address or port'),
      VlessIssue.uuid => ('UUID 格式有误', 'Invalid UUID'),
      VlessIssue.publicKey => (
        'REALITY 公钥缺失或格式有误',
        'Missing or invalid REALITY public key',
      ),
      VlessIssue.shortId => (
        'REALITY 短 ID 可留空，填写时要用偶数位十六进制字符，最多 16 位',
        'Use 0 to 16 hex digits in pairs for the REALITY short ID',
      ),
      VlessIssue.serverName => (
        'TLS 服务器名称无效或存在冲突',
        'Invalid or conflicting TLS server names',
      ),
      VlessIssue.fingerprint => (
        '内核不支持指定的 TLS 指纹',
        'Unsupported TLS fingerprint',
      ),
      VlessIssue.security => (
        '安全设置缺失、冲突或不受支持',
        'Missing, conflicting or unsupported security settings',
      ),
      VlessIssue.transport => (
        '传输方式、路径或 ALPN 设置无效',
        'Invalid transport, path or ALPN',
      ),
      VlessIssue.flow => (
        '请核对流控设置。Vision 需要在原始 TCP 上使用 TLS 或 REALITY',
        'Check flow. Vision requires TCP with TLS or REALITY',
      ),
      VlessIssue.encoding => (
        'UDP 封装设置冲突，Vision 需要 XUDP',
        'Conflicting UDP settings. Vision requires XUDP',
      ),
      VlessIssue.multiplex => (
        '内核不支持该多路复用设置',
        'Unsupported multiplexing settings',
      ),
      _ => ('请检查链接参数是否重复或不受支持', 'Check for duplicate or unsupported options'),
    };
    return chinese
        ? '第 $number 个节点的 VLESS 参数无效。$zh。'
        : 'Invalid VLESS settings at node $number. $en.';
  }

  Future<bool> _reviewPartial(PartialImport summary) async {
    if (!mounted) return false;
    final zh = _zh;
    final reason = _vlessFailure(summary.first.number, summary.first.issue, zh);
    return await AdaptiveDialog.show<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
            scrollable: true,
            title: Text(
              zh
                  ? '仅导入其余 ${summary.kept} 个节点？'
                  : 'Import the remaining ${summary.kept} nodes?',
            ),
            content: Text(
              zh
                  ? '$reason\n\n将跳过 ${summary.skipped} 个 VLESS 节点，并从策略组移除它们。后续更新仍会检查完整订阅。'
                  : '$reason\n\n${summary.skipped} VLESS nodes will be omitted from the profile and its groups. Future updates still check the entire subscription.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: Text(zh ? '取消' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(zh ? '导入其余节点' : 'Import remaining'),
              ),
            ],
          ),
        ) ??
        false;
  }

  static String _profileFailure(ProfilesProvider provider, bool chinese) {
    final status = provider.importStatus;
    final line = provider.importNodeNumber;
    final (zh, en) = switch (provider.importIssue) {
      ImportIssue.openVpn when line != null => (
        'OpenVPN 第 $line 行的指令有冲突、格式错误或暂不支持。请使用内嵌证书和密钥。',
        'Check OpenVPN line $line for invalid or unsupported options. Use inline certificates and keys.',
      ),
      ImportIssue.openVpn => (
        'OpenVPN 需要登录。请手动更新配置并填写凭据。',
        'OpenVPN requires a login. Refresh the profile manually to enter credentials.',
      ),
      ImportIssue.address => (
        '请检查订阅地址或重定向链接',
        'Check the subscription URL and redirects',
      ),
      ImportIssue.network
          when status == 401 || status == 403 || status == 410 =>
        (
          '订阅服务器拒绝访问（HTTP $status），请确认链接和订阅有效期。',
          'Access denied (HTTP $status). Check your subscription link and expiry date.',
        ),
      ImportIssue.network when status == 429 => (
        '订阅请求过于频繁，请稍后再试。',
        'The subscription server is rate limiting requests. Try again later.',
      ),
      ImportIssue.network when status != null => (
        '订阅服务器返回 HTTP $status，请检查订阅是否有效',
        'Subscription server returned HTTP $status',
      ),
      ImportIssue.network => (
        '无法连接订阅服务器，请检查网络和 DNS',
        'Cannot reach the subscription server. Check your network and DNS.',
      ),
      ImportIssue.encryptedDns => (
        '严格 DNS 无法解析订阅服务器，请检查加密上游。',
        'Strict DNS could not resolve the subscription server. Check the encrypted resolvers.',
      ),
      ImportIssue.tls => (
        '订阅服务器 TLS 握手失败，请检查证书和系统时间',
        'TLS handshake failed. Check the certificate and system clock.',
      ),
      ImportIssue.probeStatus => (
        '配置中的 expected-status 与内核支持的 HTTP 200–399 不一致。已保留原配置。',
        'The expected-status setting differs from the HTTP 200–399 range accepted by the engine. No changes were saved.',
      ),
      ImportIssue.nodeTls => (
        '节点或插件的 TLS 校验选项不受支持，未保存配置。',
        'Unsupported TLS verification setting in a node or plugin. The profile was not saved.',
      ),
      ImportIssue.timeout => (
        '订阅下载超时，请稍后重试',
        'Subscription download timed out',
      ),
      ImportIssue.size => ('配置超过 16 MiB', 'Profile exceeds 16 MiB'),
      ImportIssue.encoding => (
        '订阅内容需要使用 UTF-8 编码',
        'Subscription must use UTF-8',
      ),
      ImportIssue.webPage => (
        '链接返回了网页。请登录服务商后台，复制完整的 Clash Meta 或 VLESS 订阅地址。',
        'This link returned a web page. Sign in to your provider and copy the full Clash Meta or VLESS subscription URL.',
      ),
      ImportIssue.vless => (
        _vlessFailure(
          provider.importNodeNumber,
          provider.importVlessIssue,
          true,
        ),
        _vlessFailure(
          provider.importNodeNumber,
          provider.importVlessIssue,
          false,
        ),
      ),
      ImportIssue.routing => (
        '当前内核无法编译路由条件，请检查 HTTP、正则或 WASM 规则和内核版本',
        'Check HTTP, regex or WASM routing conditions and the engine version.',
      ),
      ImportIssue.engine => (
        '内核未通过配置校验，请检查协议选项和规则集。已保留原配置。',
        'Engine validation failed. Check protocol options and rule sets. The previous profile was kept.',
      ),
      ImportIssue.storage => (
        '无法保存配置，请检查可用空间',
        'Cannot save profile. Check available storage.',
      ),
      ImportIssue.changed => (
        '下载期间配置已更改，请重新打开配置后再试',
        'The profile changed during download. Reopen it and try again.',
      ),
      _ => (
        '无法解析配置，请检查节点协议、策略组和规则引用',
        'Invalid profile. Check node protocols, groups and rule targets.',
      ),
    };
    return chinese ? zh : en;
  }

  static String _refreshMessage(
    ProfilesProvider provider,
    bool success,
    bool zh,
  ) {
    if (!success) return _profileFailure(provider, zh);
    return _profileSuccess(provider, zh, refreshed: true);
  }

  void _handleFileImport() async {
    final provider = context.read<ProfilesProvider>();

    try {
      final file = await ProfileDocument.pick();
      if (!mounted || file == null) return;
      final success = await provider.addProfileFromFile(
        file.name,
        file.source,
        file.content,
        localListeners: true,
        review: _reviewPartial,
        login: _vpnLogin,
      );
      if (mounted) _importResult(provider, success);
    } catch (e) {
      if (!mounted) return;
      if (e is PlatformException && e.code == 'limit') {
        _showSnackBar(_zh ? '配置超过 16 MiB' : 'Profile exceeds 16 MiB');
      } else {
        _showSnackBar(
          _zh
              ? '无法读取文件，请选择非空的 UTF-8 配置文件'
              : 'Select a readable, non-empty UTF-8 profile',
        );
      }
    }
  }

  void _handleClipboardImport() async {
    final l10n = AppLocalizations.of(context);
    // Get provider reference before any async operations
    final provider = context.read<ProfilesProvider>();

    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;

      if (data?.text != null && data!.text!.isNotEmpty) {
        final clipboardText = data.text!.trim();

        // Generate a unique name with timestamp
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final name = 'Clipboard_$timestamp';

        final success = ProfileDownload.isSubscription(clipboardText)
            ? await provider.addProfileFromUrl(
                name,
                clipboardText,
                review: _reviewPartial,
                login: _vpnLogin,
              )
            : await provider.addProfileFromFile(
                name,
                'clipboard',
                data.text!,
                review: _reviewPartial,
                login: _vpnLogin,
              );
        if (mounted) _importResult(provider, success);
      } else {
        _showSnackBar(l10n?.noData ?? 'Clipboard is empty');
      }
    } catch (_) {
      if (!mounted) return;
      _showSnackBar(_zh ? '无法读取剪贴板' : 'Cannot read clipboard');
    }
  }

  void _handleProfileAction(
    ProfileConfig profile,
    String action,
    ProfilesProvider provider,
  ) async {
    final l10n = AppLocalizations.of(context);

    switch (action) {
      case 'nodes':
        if (profile.type != 'file' || profile.source != 'manual') return;
        try {
          final original = await provider.getProfileConfigContent(profile.id);
          if (original == null || !mounted) return;
          final nodes = await compute(ManualNodes.read, original);
          if (!mounted) return;
          final saved = await showAppBottomSheet<bool>(
            context: context,
            enableDrag: false,
            builder: (_) => ManualNodesSheet(
              nodes: nodes,
              save: (text) => provider.saveProfileConfigContent(
                profile.id,
                text,
                originalContent: original,
              ),
            ),
          );
          if (saved == true && mounted) {
            _showSnackBar(_zh ? '节点已保存' : 'Nodes saved');
          }
        } catch (_) {
          if (mounted) {
            _showSnackBar(
              _zh
                  ? '该配置包含自定义内容，请使用配置编辑器。'
                  : 'Use the profile editor to preserve custom settings.',
            );
          }
        }
        break;
      case 'webdav':
        await _webDav(profile);
        break;
      case 'wasm':
        await _applyModule(profile, provider);
        break;
      case 'update':
        final success = await provider.updateProfile(
          profile.id,
          login: _vpnLogin,
        );
        if (!mounted) return;
        _showSnackBar(_refreshMessage(provider, success, _zh));
        break;
      case 'edit':
        _showEditProfileDialog(context, profile, provider);
        break;
      case 'local-rules':
        final zh = Localizations.localeOf(context).languageCode == 'zh';
        final saved = await AdaptiveDialog.show<bool>(
          context: context,
          builder: (_) => _ProfileConfigEditor(
            title: zh ? '自定义规则' : 'Custom rules',
            rules: true,
            hint: zh
                ? '输入 YAML、JSON、TOML 或每行一条规则。右上角可导入文件、链接、模块和预设。清空后保存可移除自定义规则。'
                : 'Enter YAML, JSON, TOML or one rule per line. Import files, URLs, modules and presets from the menu. Clear and save to remove overrides.',
            original: profile.ruleOverrides,
            save: (value) async =>
                await provider.saveRuleOverrides(
                  profile.id,
                  value,
                  original: profile.ruleOverrides,
                )
                ? null
                : provider.error ?? 'Could not save the local rules.',
          ),
        );
        if (saved == true && mounted) {
          _showSnackBar(zh ? '自定义规则已保存' : 'Custom rules saved');
        }
        break;
      case 'delete':
        AdaptiveDialog.show(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              title: Text(l10n?.deleteProfile ?? 'Delete Profile'),
              content: Text(
                l10n?.deleteProfileConfirm ??
                    'Are you sure you want to delete this profile?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: Text(l10n?.cancel ?? 'Cancel'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: () async {
                    Navigator.pop(dialogContext);
                    await provider.deleteProfile(profile.id);
                    if (!mounted) return;
                    _showSnackBar('Profile deleted');
                  },
                  child: Text(l10n?.delete ?? 'Delete'),
                ),
              ],
            );
          },
        );
        break;
    }
  }

  void _showEditProfileDialog(
    BuildContext context,
    ProfileConfig profile,
    ProfilesProvider provider,
  ) {
    showAppBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _EditProfileSheet(
        profile: profile,
        provider: provider,
        onSaved: () {
          if (mounted) _showSnackBar('Profile saved');
        },
      ),
    );
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  IconData _getProfileTypeIcon(String type) {
    switch (type) {
      case 'url':
        return Icons.link;
      case 'file':
        return Icons.insert_drive_file;
      case 'qrcode':
        return Icons.qr_code;
      default:
        return Icons.description;
    }
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  String _formatTraffic(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    // Always show 2 decimal places for GB and above
    if (unitIndex >= 3) {
      return '${value.toStringAsFixed(2)} ${units[unitIndex]}';
    }
    return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unitIndex]}';
  }
}

class _ProfileConfigEditor extends StatefulWidget {
  const _ProfileConfigEditor({
    required this.title,
    required this.original,
    required this.save,
    this.hint,
    this.rules = false,
  });

  final String title;
  final bool rules;
  final String? hint;
  final String original;
  final Future<String?> Function(String) save;

  @override
  State<_ProfileConfigEditor> createState() => _ProfileConfigEditorState();
}

class _ProfileConfigEditorState extends State<_ProfileConfigEditor> {
  late final _controller = TextEditingController(text: widget.original);
  bool _saving = false;
  bool _importing = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    final failure = await widget.save(_controller.text);
    if (!mounted) return;
    if (failure == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = false;
      _error = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final l10n = AppLocalizations.of(context);
    return PopScope<bool>(
      canPop: !_saving,
      child: AlertDialog(
        title: Row(
          children: [
            Expanded(child: Text(widget.title)),
            if (widget.rules)
              RuleImportMenu(
                controller: _controller,
                enabled: !_saving,
                onBusy: (busy) => setState(() {
                  _importing = busy;
                  _error = null;
                }),
              ),
          ],
        ),
        content: SizedBox(
          width: 720,
          height: MediaQuery.sizeOf(context).height * 0.6,
          child: TextField(
            controller: _controller,
            readOnly: _saving || _importing,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: TextInputType.multiline,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              hintText: widget.hint,
              errorMaxLines: 4,
              errorText: zh && _error != null
                  ? '保存失败。请检查配置和存储空间。若原配置已更新，请重新打开编辑器。'
                  : _error,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          FilledButton(
            onPressed: _saving || _importing ? null : _save,
            child: _saving
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(l10n?.save ?? 'Save'),
          ),
        ],
      ),
    );
  }
}

/// Edit Profile Bottom Sheet - Material Design 3 Expressive
class _EditProfileSheet extends StatefulWidget {
  final ProfileConfig profile;
  final ProfilesProvider provider;
  final VoidCallback? onSaved;

  const _EditProfileSheet({
    required this.profile,
    required this.provider,
    this.onSaved,
  });

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late TextEditingController _nameController;
  late TextEditingController _urlController;
  late TextEditingController _intervalController;
  late bool _autoUpdate;
  bool _isSaving = false;
  int? _configSize;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile.name);
    _urlController = TextEditingController(
      text: widget.profile.type == 'url' ? widget.profile.source : '',
    );
    _intervalController = TextEditingController(
      text: widget.profile.autoUpdateInterval.toString(),
    );
    _autoUpdate = widget.profile.autoUpdate;
    _loadConfigSize();
  }

  Future<void> _loadConfigSize() async {
    final size = await widget.provider.getProfileConfigSize(widget.profile.id);
    if (mounted) {
      setState(() {
        _configSize = size;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _intervalController.dispose();
    super.dispose();
  }

  String _formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  String _formatTimeAgo(DateTime dateTime, bool zh) {
    final difference = DateTime.now().difference(dateTime);
    if (difference.isNegative || difference.inDays >= 30) {
      return MaterialLocalizations.of(context).formatShortDate(dateTime);
    }
    if (difference.inMinutes < 1) return zh ? '刚刚' : 'Just now';
    if (difference.inHours < 1) {
      return zh
          ? '${difference.inMinutes} 分钟前'
          : '${difference.inMinutes} min ago';
    }
    if (difference.inDays < 1) {
      return zh ? '${difference.inHours} 小时前' : '${difference.inHours} hr ago';
    }
    if (zh) return '${difference.inDays} 天前';
    return difference.inDays == 1
        ? '1 day ago'
        : '${difference.inDays} days ago';
  }

  Future<void> _handleSave() async {
    if (_isSaving) return;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(zh ? '名称不能为空' : 'Enter a profile name.')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final interval = int.tryParse(_intervalController.text.trim());
      if (_autoUpdate &&
          (interval == null || interval <= 0 || interval > 525600)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              zh
                  ? '更新间隔应为 1 至 525600 分钟'
                  : 'Enter an interval of 1 to 525600 minutes.',
            ),
          ),
        );
        return;
      }

      final success = await widget.provider.editProfile(
        id: widget.profile.id,
        name: _nameController.text.trim(),
        source: widget.profile.type == 'url'
            ? _urlController.text.trim()
            : null,
        autoUpdate: _autoUpdate,
        autoUpdateInterval: interval ?? widget.profile.autoUpdateInterval,
      );

      if (!mounted) return;

      if (success) {
        widget.onSaved?.call();
        Navigator.pop(context);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.provider.importIssue == ImportIssue.address
                  ? (zh ? '请检查订阅地址' : 'Check the subscription URL.')
                  : (zh ? '配置保存失败' : 'Could not save the profile.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _handleUpdate() async {
    if (_isSaving || widget.profile.type != 'url') return;
    final zh = Localizations.localeOf(context).languageCode == 'zh';

    setState(() => _isSaving = true);

    try {
      final success = await widget.provider.updateProfile(
        widget.profile.id,
        login: (servers) async =>
            mounted ? requestOpenVpnLogin(context, servers) : null,
      );
      if (!mounted) return;
      final message = _ProfilesScreenState._refreshMessage(
        widget.provider,
        success,
        zh,
      );
      if (success) {
        await _loadConfigSize();
        if (!mounted) return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _openConfigEditor() async {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final content = await widget.provider.getProfileConfigContent(
      widget.profile.id,
    );
    if (!mounted) return;
    if (content == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(zh ? '未找到配置文件' : 'Configuration file was not found'),
        ),
      );
      return;
    }

    final saved = await AdaptiveDialog.show<bool>(
      context: context,
      builder: (_) => _ProfileConfigEditor(
        title: zh ? '编辑配置' : 'Edit configuration',
        original: content,
        save: (value) async =>
            await widget.provider.saveProfileConfigContent(
              widget.profile.id,
              value,
              originalContent: content,
            )
            ? null
            : widget.provider.error ?? 'Could not save the configuration.',
      ),
    );

    if (saved == true && mounted) {
      await _loadConfigSize();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(zh ? '配置已保存' : 'Configuration saved')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final isUrlType = widget.profile.type == 'url';
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final lastUpdated = widget.provider.profiles
        .where((profile) => profile.id == widget.profile.id)
        .firstOrNull
        ?.lastUpdated;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Drag handle
                    Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.4,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            zh ? '编辑配置' : 'Edit profile',
                            style: textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: MaterialLocalizations.of(context)
                              .closeButtonTooltip,
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                          style: IconButton.styleFrom(
                            backgroundColor:
                                colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Name field
                    TextField(
                      controller: _nameController,
                      decoration: InputDecoration(
                        labelText: zh ? '名称' : 'Name',
                        hintText: zh ? '输入配置名称' : 'Profile name',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        filled: true,
                        fillColor: colorScheme.surfaceContainerLow,
                      ),
                    ),
                    const SizedBox(height: 16),

                    // URL field (only for URL type)
                    if (isUrlType) ...[
                      TextField(
                        controller: _urlController,
                        decoration: InputDecoration(
                          labelText: 'URL',
                          hintText: 'https://',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          filled: true,
                          fillColor: colorScheme.surfaceContainerLow,
                        ),
                        keyboardType: TextInputType.url,
                        maxLines: 1,
                      ),
                      const SizedBox(height: 20),
                    ],
                    if (isUrlType ||
                        widget.profile.providerRefreshAt.isNotEmpty) ...[
                      // Auto update switch
                      Material(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        clipBehavior: Clip.antiAlias,
                        child: SwitchListTile(
                          title: Text(zh ? '自动更新' : 'Auto update'),
                          value: _autoUpdate,
                          onChanged: (value) {
                            setState(() => _autoUpdate = value);
                          },
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Auto update interval (only show when auto update is enabled)
                      AppMotion.resize(
                        context,
                        child: _autoUpdate && isUrlType
                            ? Column(
                                children: [
                                  TextField(
                                    controller: _intervalController,
                                    decoration: InputDecoration(
                                      labelText: zh
                                          ? '自动更新间隔（分钟）'
                                          : 'Update interval (minutes)',
                                      hintText: '180',
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      filled: true,
                                      fillColor:
                                          colorScheme.surfaceContainerLow,
                                    ),
                                    keyboardType: TextInputType.number,
                                  ),
                                  const SizedBox(height: 20),
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],

                    // Config info section
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            zh ? '配置' : 'Configuration',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            children: [
                              if (_configSize != null) ...[
                                Text(
                                  _formatFileSize(_configSize!),
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                if (lastUpdated != null)
                                  Text(
                                    '  ·  ',
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                              if (lastUpdated != null)
                                Text(
                                  _formatTimeAgo(lastUpdated, zh),
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // Action buttons
                          Wrap(
                            children: [
                              // Edit config button
                              OutlinedButton.icon(
                                onPressed: _isSaving ? null : _openConfigEditor,
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                label: Text(zh ? '编辑' : 'Edit'),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 10,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Update button (only for URL type)
                              if (isUrlType)
                                OutlinedButton.icon(
                                  onPressed: _isSaving ? null : _handleUpdate,
                                  icon: _isSaving
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: colorScheme.primary,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.cloud_upload_outlined,
                                          size: 18,
                                        ),
                                  label: Text(zh ? '更新' : 'Update'),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _isSaving ? null : _handleSave,
                icon: _isSaving
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colorScheme.onPrimary,
                        ),
                      )
                    : const Icon(Icons.save_outlined),
                label: Text(zh ? '保存' : 'Save'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
