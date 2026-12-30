import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart' show compute;

import '../services/custom_node.dart';
import '../services/openvpn_import.dart';
import '../services/subscription_content.dart';
import 'adaptive_dialog.dart';

typedef LocalNodeInput = ({String title, String text});

Future<(String, String)?> requestOpenVpnLogin(
  BuildContext context,
  List<String> servers,
) async {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  final user = TextEditingController();
  final pass = TextEditingController();
  try {
    return await AdaptiveDialog.show<(String, String)>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('OpenVPN'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            Text(
              zh ? '此配置要求登录。凭据随本地配置保存，服务连接时会发给配置指定的 VPN 服务器。' : 'This profile requires a login. Credentials are saved with the local profile and sent to its VPN server when connecting.',
            ),
            Text(servers.join('\n')),
            TextField(
              controller: user,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(labelText: zh ? '用户名' : 'Username'),
            ),
            TextField(
              controller: pass,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              decoration: InputDecoration(labelText: zh ? '密码' : 'Password'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (user.text.isEmpty || pass.text.isEmpty) return;
              Navigator.pop(dialog, (user.text, pass.text));
            },
            child: Text(zh ? '继续' : 'Continue'),
          ),
        ],
      ),
    );
  } finally {
    user.dispose();
    pass.dispose();
  }
}

class CustomNodeEditor extends StatefulWidget {
  const CustomNodeEditor({super.key});
  @override
  State<CustomNodeEditor> createState() => _CustomNodeEditorState();
}

class _CustomNodeEditorState extends State<CustomNodeEditor> {
  bool _checking = false;
  final _fields = <String, TextEditingController>{};
  NodeKind? _kind;
  bool _tls = true;
  bool _vision = false;
  String _network = 'tcp';
  String _fingerprint = 'chrome';
  String? _error;
  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  TextEditingController _field(String k) =>
      _fields.putIfAbsent(k, TextEditingController.new);
  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _select(NodeKind? kind) {
    if (kind == _kind) return;
    setState(() {
      // Preserve pasted data while comparing manual protocols. Credentials
      // entered into a protocol form are scoped to that protocol.
      for (final entry in _fields.entries) {
        if (entry.key != 'name' && entry.key != 'raw') entry.value.clear();
      }
      _kind = kind;
      _tls = true;
      _vision = false;
      _error = null;
      _network = kind == NodeKind.openvpn ? 'udp' : 'tcp';
      _fingerprint = 'chrome';
      _field('cipher').text = CustomNode.methods.first;
    });
  }

  Future<void> _save() async {
    if (_checking) return;
    final kind = _kind;
    final title = _field('name').text.trim();
    if (title.isEmpty ||
        title.length > 128 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(title)) {
      setState(() => _error = _zh ? '请填写名称' : 'Enter a name');
      return;
    }
    setState(() => _checking = true);
    try {
      final text = kind == null
          ? await compute(_readNodes, (_field('raw').text, title))
          : CustomNode.compose(
              kind,
              {for (final e in _fields.entries) e.key: e.value.text},
              tls: _tls,
              network: _network,
              vision: _vision,
              fingerprint: _fingerprint,
            );
      if (!mounted) return;
      Navigator.pop<LocalNodeInput>(context, (title: title, text: text));
    } on OpenVpnOptionError catch (e) {
      if (!mounted) return;
      setState(
        () => _error = _zh
            ? 'OpenVPN 第 ${e.line} 行有冲突或不支持的指令'
            : 'Unsupported OpenVPN option at line ${e.line}',
      );
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = _zh
            ? '请检查地址、端口、身份凭据和传输选项'
            : 'Check the address, port, credentials and transport options.',
      );
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  static String _readNodes((String, String) entry) =>
      SubscriptionContent.customNodes(entry.$1, entry.$2);

  @override
  Widget build(BuildContext context) {
    final zh = _zh;
    final kind = _kind;
    Widget field(
      String key,
      String caption, {
      bool hidden = false,
      bool number = false,
      String? hint,
    }) => TextField(
      key: ValueKey('custom-$key'),
      controller: _field(key),
      obscureText: hidden,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      keyboardType: number ? TextInputType.number : TextInputType.text,
      decoration: InputDecoration(
        labelText: caption,
        hintText: hint,
        border: const OutlineInputBorder(),
      ),
    );
    Widget choice(
      String label,
      String selected,
      List<String> items,
      ValueChanged<String> changed,
    ) => DropdownButtonFormField<String>(
      key: ValueKey('$label-${kind?.name}'),
      isExpanded: true,
      initialValue: selected,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: [
        for (final s in items)
          DropdownMenuItem(
            value: s,
            child: Text(s, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (v) {
        if (v != null) setState(() => changed(v));
      },
    );
    return AlertDialog(
      scrollable: true,
      title: Text(zh ? '添加自定义节点' : 'Add custom nodes'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            field('name', zh ? '配置名称' : 'Profile name'),
            DropdownButtonFormField<String>(
              key: const ValueKey('custom-mode'),
              initialValue: kind?.name ?? 'paste',
              isExpanded: true,
              decoration: InputDecoration(
                labelText: zh ? '导入方式或协议' : 'Format or protocol',
                border: const OutlineInputBorder(),
              ),
              items: [
                DropdownMenuItem(
                  value: 'paste',
                  child: Text(
                    zh
                        ? '分享链接 / YAML / JSON / .ovpn'
                        : 'Link / YAML / JSON / .ovpn',
                  ),
                ),
                for (final protocol in NodeKind.values)
                  DropdownMenuItem(
                    value: protocol.name,
                    child: Text(protocol.label),
                  ),
              ],
              onChanged: (v) => _select(
                v == null || v == 'paste' ? null : NodeKind.values.byName(v),
              ),
            ),
            if (kind == null) ...[
              TextField(
                key: const ValueKey('custom-raw'),
                controller: _field('raw'),
                minLines: 4,
                maxLines: 9,
                enableSuggestions: false,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                decoration: InputDecoration(
                  labelText: zh ? '节点内容' : 'Node definitions',
                  hintText: zh ? '每行一个分享链接，或粘贴 Clash 节点、节点列表、OpenVPN 客户端配置。' : 'One share link per line, a Clash node or list, or an OpenVPN client profile.',
                  border: const OutlineInputBorder(),
                ),
              ),
            ] else ...[
              field('server', zh ? '服务器' : 'Server'),
              field('port', zh ? '端口' : 'Port', number: true),
              if (kind.uuid) field('uuid', 'UUID'),
              if (kind.account) field('username', zh ? '用户名' : 'Username'),
              if (kind == NodeKind.ss)
                choice(
                  zh ? '加密方式' : 'Cipher',
                  _field('cipher').text,
                  CustomNode.methods,
                  (s) => _field('cipher').text = s,
                ),
              if (kind == NodeKind.tuic || !kind.uuid)
                field('password', zh ? '密码' : 'Password', hidden: true),
              if (kind.stream || kind == NodeKind.openvpn)
                choice(
                  zh ? '传输方式' : 'Transport',
                  _network,
                  kind == NodeKind.openvpn
                      ? ['udp', 'tcp']
                      : ['tcp', 'ws', 'grpc'],
                  (v) {
                    _network = v;
                    if (v != 'tcp') _vision = false;
                  },
                ),
              if (kind == NodeKind.http ||
                  kind == NodeKind.vmess ||
                  kind == NodeKind.vless)
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('TLS'),
                  value: _tls,
                  onChanged: (enabled) => setState(() {
                    _tls = enabled;
                    if (!enabled) {
                      _vision = false;
                      for (final k in ['publicKey', 'shortId', 'sni']) {
                        _fields[k]?.clear();
                      }
                    }
                  }),
                ),
              if (_tls && kind != NodeKind.ss && kind != NodeKind.socks5)
                field('sni', zh ? '证书域名（可选）' : 'TLS server name (optional)'),
              if (_tls && kind.stream)
                choice(zh ? '客户端指纹' : 'Client fingerprint', _fingerprint, [
                  'chrome',
                  'ios',
                  'randomized',
                  'off',
                ], (v) => _fingerprint = v),
              if (kind.stream && _network == 'ws') ...[
                field('host', 'Host'),
                field('path', zh ? '路径' : 'Path', hint: '/'),
              ],
              if (kind.stream && _network == 'grpc')
                field('path', 'gRPC service name'),
              if (kind == NodeKind.vless && _tls) ...[
                if (_network == 'tcp')
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('XTLS Vision'),
                    value: _vision,
                    onChanged: (v) => setState(() => _vision = v),
                  ),
                field(
                  'publicKey',
                  zh ? 'REALITY 公钥（可选）' : 'REALITY public key (optional)',
                ),
                field('shortId', 'REALITY Short ID'),
              ],
            ],
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(zh ? '取消' : 'Cancel'),
        ),
        FilledButton(
          onPressed: _checking ? null : _save,
          child: Text(zh ? '导入为本地配置' : 'Import as local profile'),
        ),
      ],
    );
  }
}
