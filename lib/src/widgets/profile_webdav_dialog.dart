import 'package:arcadia_expressive/material.dart';

import '../services/android_probe_dns.dart';
import '../services/profile_download.dart';
import '../services/profile_webdav.dart';
import '../services/storage_service.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import 'adaptive_button.dart';
import 'adaptive_dialog.dart';

/// A download returns a local snapshot. Uploads require explicit confirmation
/// before replacing the exact remote version read in this dialog.
class ProfileWebDavDialog extends StatefulWidget {
  final ProfileConfig? upload;
  const ProfileWebDavDialog({super.key, this.upload});

  @override
  State<ProfileWebDavDialog> createState() => _ProfileWebDavDialogState();
}

class _ProfileWebDavDialogState extends State<ProfileWebDavDialog> {
  final _url = TextEditingController();
  final _user = TextEditingController();
  final _secret = TextEditingController();
  bool _busy = false;
  String? _error;
  ProfileWebDav? _conflict;
  String? _snapshot;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _secret.dispose();
    super.dispose();
  }

  Future<void> _transfer(bool zh) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final existing = _conflict;
    setState(() {
      _busy = true;
      _error = null;
      _conflict = null;
    });
    try {
      final client =
          existing ??
          ProfileWebDav(_url.text, username: _user.text, secret: _secret.text);
      final profile = widget.upload;
      if (profile == null) {
        final text = await client.fetch();
        if (mounted) Navigator.pop(context, text);
        return;
      }
      final snapshot = existing == null
          ? await StorageService.instance.getProfileConfig(profile.id)
          : _snapshot;
      if (snapshot == null) throw const FormatException('Profile unavailable');
      if (!mounted) return;
      try {
        await client.store(snapshot, replace: existing != null);
      } on SubscriptionStatus catch (e) {
        if (e.status != 412 || existing != null) rethrow;
        await client.fetch();
        if (!mounted) return;
        if (client.canReplace) {
          _conflict = client;
          _snapshot = snapshot;
          _error = zh ? '远端文件已存在。替换后将丢失远端的原配置。' : 'This file already exists. Replacing it removes the remote profile.';
        } else {
          _error = zh
              ? '服务器未提供强 ETag，请使用新文件名。'
              : 'No strong ETag. Choose a new filename.';
        }
        return;
      }
      if (mounted) Navigator.pop(context, '');
    } on SubscriptionStatus catch (e) {
      _error = e.status == 412
          ? (zh
                ? '远端配置已变更，请重新确认。'
                : 'Remote profile changed. Review and retry.')
          : 'WebDAV HTTP ${e.status}';
    } on FormatException {
      _error = zh
          ? '请检查 HTTPS 文件地址、凭据和配置格式。'
          : 'Check the HTTPS file URL, credentials and profile format.';
    } on MaintenanceDnsFailure {
      _error = zh ? '严格 DNS 无法解析 WebDAV 服务器，请检查加密上游。' : 'Strict DNS could not resolve the WebDAV server. Check the encrypted resolvers.';
    } catch (_) {
      _error = zh
          ? '操作失败，请检查连接和服务器证书。'
          : 'Transfer failed. Check the connection and server certificate.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final upload = widget.upload;
    final locked = _busy || _conflict != null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    Widget field(
      String label,
      TextEditingController controller, {
      String? hint,
      TextInputType? keyboardType,
      bool secret = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Text(label, style: theme.textTheme.labelLarge),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            enabled: !locked,
            keyboardType: keyboardType,
            textInputAction: secret
                ? TextInputAction.done
                : TextInputAction.next,
            obscureText: secret,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: hint),
          ),
        ),
      ],
    );

    return PopScope(
      canPop: !_busy,
      child: AdaptiveDialog(
        scrollable: true,
        title: Text(
          upload == null
              ? (zh ? '从 WebDAV 导入' : 'Import from WebDAV')
              : (zh ? '备份到 WebDAV' : 'Back up to WebDAV'),
        ),
        content: SizedBox(
          width: 448,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              Text(
                upload == null
                    ? (zh
                          ? '将配置保存为本地副本。使用 Bearer 令牌时留空用户名。'
                          : 'Saves a local copy. Leave the username blank when using a bearer token.')
                    : (zh
                          ? '原始配置「${upload.name}」可能含节点密码。使用 Bearer 令牌时留空用户名。'
                          : 'The source profile “${upload.name}” may contain proxy passwords. Leave the username blank for a bearer token.'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              field(
                zh ? 'HTTPS 文件地址' : 'HTTPS file URL',
                _url,
                keyboardType: TextInputType.url,
                hint: 'https://host/dav/profile.yaml',
              ),
              field(zh ? '用户名' : 'Username', _user),
              field(
                zh ? '密码或 Bearer 令牌' : 'Password or bearer token',
                _secret,
                secret: true,
              ),
              if (_busy || _error != null)
                AppMotion.resize(
                  context,
                  alignment: Alignment.topCenter,
                  child: _busy
                      ? const LinearProgressIndicator()
                      : Semantics(
                          liveRegion: true,
                          child: Container(
                            decoration: BoxDecoration(
                              color: _conflict == null
                                  ? colors.errorContainer
                                  : colors.tertiaryContainer,
                              borderRadius: AppShapes.medium,
                            ),
                            padding: const EdgeInsets.all(12),
                            child: Text(
                              _error!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: _conflict == null
                                    ? colors.onErrorContainer
                                    : colors.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ),
                ),
            ],
          ),
        ),
        actions: [
          AdaptiveTextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          AdaptiveButton(
            onPressed: _busy ? null : () => _transfer(zh),
            child: Text(
              _conflict != null
                  ? (zh ? '替换远端文件' : 'Replace remote file')
                  : upload == null
                  ? (zh ? '导入' : 'Import')
                  : (zh ? '上传' : 'Upload'),
            ),
          ),
        ],
      ),
    );
  }
}
