import 'package:arcadia_expressive/material.dart';

import '../services/profile_download.dart';
import '../services/profile_webdav.dart';
import '../services/storage_service.dart';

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
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          upload == null
              ? (zh ? '从 WebDAV 导入' : 'Import from WebDAV')
              : (zh ? '备份到 WebDAV' : 'Back up to WebDAV'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              upload == null
                  ? (zh
                        ? '保存为本地副本。登录凭据仅用于本次操作。'
                        : 'Save a local copy. Credentials are used for this transfer only.')
                  : (zh
                        ? '将上传「${upload.name}」的原始配置，可能含节点密码。仅使用可信服务器。'
                        : 'The source profile “${upload.name}” may contain proxy passwords. Use a trusted server.'),
            ),
            TextField(
              controller: _url,
              enabled: !locked,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: zh ? 'HTTPS 文件地址' : 'HTTPS file URL',
                hintText: 'https://host/dav/profile.yaml',
              ),
            ),
            TextField(
              controller: _user,
              enabled: !locked,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: zh ? '用户名（令牌登录时留空）' : 'Username (blank for token)',
              ),
            ),
            TextField(
              controller: _secret,
              enabled: !locked,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: zh ? '密码或 Bearer 令牌' : 'Password or bearer token',
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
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
