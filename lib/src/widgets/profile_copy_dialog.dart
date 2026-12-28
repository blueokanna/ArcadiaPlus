import 'package:arcadia_expressive/material.dart';

import '../services/profile_policy.dart';

/// Saving is a separate decision after the transform has finished. A closed
/// dialog has no callback that could persist a late result.
class ProfileCopyDialog extends StatefulWidget {
  const ProfileCopyDialog({
    super.key,
    required this.name,
    required this.transform,
  });

  final String name;
  final Future<ProfilePreview> Function() transform;

  @override
  State<ProfileCopyDialog> createState() => _ProfileCopyDialogState();
}

class _ProfileCopyDialogState extends State<ProfileCopyDialog> {
  late String name = widget.name;
  late final Future<ProfilePreview> _result = widget.transform();

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return FutureBuilder<ProfilePreview>(
      future: _result,
      builder: (ctx, snapshot) {
        final data = snapshot.data;
        final error = snapshot.error;
        final summary = data?.summary;
        return AlertDialog(
          scrollable: true,
          title: Text(zh ? '检查 WASM 副本' : 'Review WASM copy'),
          content: SizedBox(
            width: 420,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (error != null)
                  Text(ProfilePolicy.failure(error, zh))
                else if (summary == null) ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(
                    zh
                        ? '正在本地运行脚本并校验输出…'
                        : 'Running locally and validating the result…',
                  ),
                ] else ...[
                  Text(
                    zh
                        ? '节点 ${summary.nodes}　策略组 ${summary.groups}　规则 ${summary.rules}'
                        : '${summary.nodes} proxies · ${summary.groups} groups · ${summary.rules} rules',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    zh
                        ? '远程规则集 ${summary.remote}　${summary.dnsChanged ? 'DNS 已更改' : 'DNS 未变'}'
                        : '${summary.remote} remote rule sets · ${summary.dnsChanged ? 'DNS changed' : 'DNS unchanged'}',
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    initialValue: name,
                    decoration: InputDecoration(
                      labelText: zh ? '副本名称' : 'Copy name',
                    ),
                    onChanged: (value) => setState(() => name = value),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    zh ? '脚本已读取当前自定义规则。副本可独立编辑，不会跟随原订阅更新。' : 'The script received your custom rules. The copy is editable and separate from subscription updates.',
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '关闭' : 'Close'),
            ),
            if (data != null)
              FilledButton(
                onPressed: name.trim().isEmpty
                    ? null
                    : () => Navigator.pop(ctx, (name.trim(), data.text)),
                child: Text(zh ? '保存副本' : 'Save copy'),
              ),
          ],
        );
      },
    );
  }
}
