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
  const CustomNodeEditor({
    super.key,
    this.initial,
    this.inProfile = false,
    this.onSave,
  });
  final ManualNode? initial;
  final bool inProfile;
  final Future<String?> Function(LocalNodeInput)? onSave;
  @override
  State<CustomNodeEditor> createState() => _CustomNodeEditorState();
}

class _CustomNodeEditorState extends State<CustomNodeEditor> {
  bool _checking = false;
  final _fields = <String, TextEditingController>{};
  NodeKind? _kind;
  NodeKind? _formKind;
  bool _rawEdited = false;
  bool _tls = true;
  bool _vision = false;
  bool _skipVerification = false;
  String _network = 'tcp';
  String _fingerprint = 'chrome';
  String? _error;
  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  TextEditingController _field(String k) =>
      _fields.putIfAbsent(k, TextEditingController.new);

  @override
  void initState() {
    super.initState();
    if (widget.initial case final node?) {
      _field('name').text = node.name;
      _field('raw').text = node.options;
      if (CustomNode.restore(node) case final form?) {
        _kind = _formKind = form.kind;
        _network = form.network;
        _tls = form.tls;
        _vision = form.vision;
        _fingerprint = form.fingerprint;
        _skipVerification = form.skipVerification;
        for (final field in form.fields.entries) {
          _field(field.key).text = field.value;
        }
      } else {
        _rawEdited = true;
      }
    }
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _select(NodeKind? kind) {
    if (_checking || kind == _kind) return;
    setState(() {
      final previous = _kind;
      if (kind == null && previous != null && !_rawEdited) {
        try {
          _field('raw').text = ManualNodes.read(_composeForm(previous))
              .single
              .options;
        } on FormatException {
          _field('raw').clear();
        }
      } else if (kind != null && kind != _formKind) {
        // Credentials from one protocol form never carry over to another.
        for (final entry in _fields.entries) {
          if (entry.key != 'name' && entry.key != 'raw') entry.value.clear();
        }
        _formKind = kind;
        _tls = true;
        _vision = false;
        _skipVerification = false;
        _network = kind == NodeKind.openvpn ? 'udp' : 'tcp';
        _fingerprint = 'chrome';
        _field('cipher').text = CustomNode.methods.first;
        _field('xhttpMode').text = 'auto';
        _field('relay').text = 'native';
      }
      _kind = kind;
      _error = null;
    });
  }

  String _composeForm(NodeKind kind) => CustomNode.compose(
    kind,
    {
      for (final entry in _fields.entries)
        if (entry.key != 'raw') entry.key: entry.value.text,
    },
    tls: _tls,
    network: _network,
    vision: _vision,
    fingerprint: _fingerprint,
    skipVerification: _skipVerification,
  );

  Future<void> _save() async {
    if (_checking) return;
    final kind = _kind;
    final title = _field('name').text.trim();
    if (title.isEmpty ||
        title.length > (widget.inProfile ? 512 : 128) ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(title)) {
      setState(() => _error = _zh ? '请填写名称' : 'Enter a name');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final text = kind == null
          ? await compute(_readNodes, (_field('raw').text, title))
          : _composeForm(kind);
      if (!mounted) return;
      final input = (title: title, text: text);
      final error = await widget.onSave?.call(input);
      if (!mounted) return;
      if (error != null) {
        setState(() => _error = error);
        return;
      }
      Navigator.pop<LocalNodeInput>(context, input);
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
    return PopScope<LocalNodeInput>(
      canPop: !_checking,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.initial != null
              ? (zh ? '编辑节点' : 'Edit node')
              : (zh ? '添加自定义节点' : 'Add custom nodes'),
        ),
        content: AbsorbPointer(
          absorbing: _checking,
          child: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [
                field(
                  'name',
                  widget.inProfile
                      ? (zh ? '节点名称' : 'Node name')
                      : (zh ? '配置名称' : 'Profile name'),
                ),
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
                    v == null || v == 'paste'
                        ? null
                        : NodeKind.values.byName(v),
                  ),
                ),
                if (kind == null) ...[
                  TextField(
                    key: const ValueKey('custom-raw'),
                    controller: _field('raw'),
                    onChanged: (value) => _rawEdited = value.isNotEmpty,
                    minLines: 4,
                    maxLines: 9,
                    enableSuggestions: false,
                    autocorrect: false,
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: zh ? '节点内容' : 'Node definitions',
                      hintText: zh
                          ? '每行一个分享链接，或粘贴 Clash 节点、节点列表、OpenVPN 客户端配置。'
                          : 'One share link per line, a Clash node or list, or an OpenVPN client profile.',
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
                  if (kind.hasPassword)
                    field('password', zh ? '密码' : 'Password', hidden: true),
                  if (kind == NodeKind.wireguard) ...[
                    field(
                      'private-key',
                      zh ? '本机私钥' : 'Local private key',
                      hidden: true,
                    ),
                    field('public-key', zh ? '对端公钥' : 'Peer public key'),
                    field(
                      'preshared-key',
                      zh ? '预共享密钥（可选）' : 'Pre-shared key (optional)',
                      hidden: true,
                    ),
                    Text(
                      zh
                          ? '请至少填写一个隧道地址。'
                          : 'Enter at least one tunnel address.',
                    ),
                    field(
                      'ip',
                      zh ? '隧道 IPv4 地址' : 'Tunnel IPv4 address',
                      hint: '10.0.0.2/32',
                    ),
                    field(
                      'ipv6',
                      zh ? '隧道 IPv6 地址' : 'Tunnel IPv6 address',
                      hint: 'fd00::2/128',
                    ),
                    field(
                      'mtu',
                      zh ? 'MTU（可选）' : 'MTU (optional)',
                      number: true,
                    ),
                    field(
                      'reserved',
                      zh ? '保留字节（可选）' : 'Reserved bytes (optional)',
                      hint: '0, 0, 0',
                    ),
                    field(
                      'dns',
                      zh
                          ? '隧道内 DNS（可选，逗号分隔）'
                          : 'Tunnel DNS (optional, comma-separated)',
                    ),
                  ],
                  if (kind.stream || kind == NodeKind.openvpn)
                    choice(
                      zh ? '传输方式' : 'Transport',
                      _network,
                      kind == NodeKind.openvpn
                          ? ['udp', 'tcp']
                          : ['tcp', 'ws', 'grpc', 'httpupgrade', 'h2', 'xhttp'],
                      (v) {
                        if (_network != v) {
                          _fields['path']?.clear();
                          _fields['host']?.clear();
                        }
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
                          _skipVerification = false;
                          for (final k in [
                            'publicKey',
                            'shortId',
                            'sni',
                            'alpn',
                          ]) {
                            _fields[k]?.clear();
                          }
                        }
                      }),
                    ),
                  if (_tls && (kind.hasTlsOptions || kind == NodeKind.openvpn))
                    field(
                      'sni',
                      zh ? '证书域名（可选）' : 'TLS server name (optional)',
                    ),
                  if (_tls && kind.stream)
                    choice(zh ? '客户端指纹' : 'Client fingerprint', _fingerprint, [
                      'chrome',
                      'ios',
                      'randomized',
                      'off',
                    ], (v) => _fingerprint = v),
                  if (kind.stream && _network != 'tcp') ...[
                    field(
                      'host',
                      _network == 'grpc' ? 'gRPC authority' : 'Host',
                    ),
                    field(
                      'path',
                      _network == 'grpc'
                          ? 'gRPC service name'
                          : zh
                          ? '路径'
                          : 'Path',
                      hint: _network == 'grpc' ? null : '/',
                    ),
                    if (_network == 'xhttp')
                      choice(
                        zh ? 'XHTTP 模式' : 'XHTTP mode',
                        _field('xhttpMode').text,
                        ['auto', 'stream-one', 'stream-up', 'packet-up'],
                        (s) => _field('xhttpMode').text = s,
                      ),
                  ],
                  if (kind == NodeKind.hysteria2) ...[
                    field(
                      'up',
                      zh ? '上行速率（Mbps）' : 'Upload (Mbps)',
                      number: true,
                    ),
                    field(
                      'down',
                      zh ? '下行速率（Mbps）' : 'Download (Mbps)',
                      number: true,
                    ),
                    field(
                      'obfsPassword',
                      zh
                          ? 'Salamander 混淆密码（可选）'
                          : 'Salamander password (optional)',
                      hidden: true,
                    ),
                  ],
                  if (kind == NodeKind.tuic)
                    choice(
                      zh ? 'UDP 转发模式' : 'UDP relay mode',
                      _field('relay').text,
                      ['native', 'quic'],
                      (s) => _field('relay').text = s,
                    ),
                  if (kind == NodeKind.vless)
                    choice(
                      zh ? 'UDP 封装' : 'Packet encoding',
                      _field('packetEncoding').text.isEmpty
                          ? 'default'
                          : _field('packetEncoding').text,
                      ['default', 'xudp'],
                      (s) => _field('packetEncoding').text = s == 'default'
                          ? ''
                          : s,
                    ),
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
                  if (_tls && kind.hasTlsOptions) ...[
                    if (kind != NodeKind.http)
                      field(
                        'alpn',
                        zh ? 'ALPN（逗号分隔）' : 'ALPN (comma-separated)',
                      ),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        zh
                            ? '跳过 TLS 证书校验'
                            : 'Skip TLS certificate verification',
                      ),
                      subtitle: _skipVerification
                          ? Text(
                              zh ? '无法验证服务器身份，连接可能被拦截。' : 'The server cannot be authenticated. Traffic may be intercepted.',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            )
                          : null,
                      value: _skipVerification,
                      onChanged: (value) =>
                          setState(() => _skipVerification = value),
                    ),
                  ],
                ],
                if (_checking) const LinearProgressIndicator(),
                if (_error case final error?)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _checking ? null : () => Navigator.pop(context),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: _checking ? null : _save,
            child: Text(
              widget.inProfile
                  ? (zh ? '应用到列表' : 'Apply to list')
                  : (zh ? '导入为本地配置' : 'Import as local profile'),
            ),
          ),
        ],
      ),
    );
  }
}
