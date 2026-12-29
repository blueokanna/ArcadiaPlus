import 'dart:async';
import 'dart:io';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:http/http.dart' show ClientException;
import 'package:mobile_scanner/mobile_scanner.dart';

import 'page_menu.dart';
import '../services/module_routing.dart';
import '../services/profile_document.dart';
import '../services/profile_download.dart';
import '../services/qx_filter.dart';
import '../services/rule_document.dart';
import '../services/rule_resource.dart';
import '../utils/platform_utils.dart';
import 'adaptive_dialog.dart';

/// The editor remains the only point of persistence. Closing the dialog or
/// abandoning a scan leaves the stored subscription and its overrides alone.
class RuleImportMenu extends StatefulWidget {
  const RuleImportMenu({
    super.key,
    required this.controller,
    required this.enabled,
    required this.onBusy,
    this.previewCatalog = RuleResource.qxCatalog,
    this.fetch = RuleResource.fetch,
  });
  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<bool> onBusy;
  final Future<List<RuleEntry>> Function(String) previewCatalog;
  final Future<String> Function(Uri) fetch;

  @override
  State<RuleImportMenu> createState() => _RuleImportMenuState();
}

class _RuleImportMenuState extends State<RuleImportMenu> {
  bool _busy = false;
  bool get zh => Localizations.localeOf(context).languageCode == 'zh';

  Future<String?> _input(String title, String hint, [String initial = '']) {
    var value = initial;
    return AdaptiveDialog.show<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (s) => value = s,
          decoration: InputDecoration(hintText: hint),
          onFieldSubmitted: (s) => Navigator.pop(ctx, s.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(zh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, value.trim()),
            child: Text(zh ? '继续' : 'Continue'),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirm(String title, String body) async =>
      await AdaptiveDialog.show<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(zh ? '继续' : 'Continue'),
            ),
          ],
        ),
      ) ==
      true;

  Future<String?> _scan() async {
    if (PlatformUtils.isOHOS) {
      return ProfileDocument.channel.invokeMethod<String>('scanRules');
    }
    var delivered = false;
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: Text(zh ? '扫描规则二维码' : 'Scan rule QR code')),
          body: MobileScanner(
            onDetect: (capture) {
              if (delivered ||
                  !ctx.mounted ||
                  ModalRoute.of(ctx)?.isCurrent != true) {
                return;
              }
              for (final code in capture.barcodes) {
                final text = code.rawValue?.trim();
                if (code.format == BarcodeFormat.qrCode &&
                    text != null &&
                    text.isNotEmpty) {
                  delivered = true;
                  Navigator.pop(ctx, text);
                  break;
                }
              }
            },
            errorBuilder: (_, _) => Center(
              child: Text(
                zh
                    ? '无法使用相机，请检查相机权限。'
                    : 'Camera unavailable. Check camera access.',
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _detail(RuleEntry item) {
    final qx = item.qx;
    if (qx == null) return item.detail;
    if (!qx.enabled) return zh ? '已停用' : 'Disabled';
    if (qx.rewrite) {
      return zh
          ? '重写资源需要 HTTP 模块授权'
          : 'Rewrite requires HTTP module authorization';
    }
    return [
      if (qx.force != null)
        zh ? '强制策略 ${qx.force}' : 'Force policy ${qx.force}',
      if (qx.devices.isNotEmpty) zh ? '限指定设备' : 'Device restricted',
      if (qx.interval < 0 || qx.devices.isNotEmpty)
        zh ? '仅导入一次' : 'One-time copy'
      else
        zh ? '更新间隔 ${qx.interval} 秒' : 'Refresh every ${qx.interval}s',
    ].join(' · ');
  }

  Future<RuleEntry?> _select(String title, List<RuleEntry> entries) async {
    var matches = entries;
    return AdaptiveDialog.show<RuleEntry>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 560,
            height: MediaQuery.sizeOf(ctx).height * 0.6,
            child: Column(
              children: [
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: zh ? '搜索模块和规则' : 'Search modules and rules',
                  ),
                  onChanged: (value) {
                    final q = value.trim().toLowerCase();
                    update(
                      () => matches = q.isEmpty
                          ? entries
                          : entries
                                .where(
                                  (e) =>
                                      e.name.toLowerCase().contains(q) ||
                                      e.detail.toLowerCase().contains(q),
                                )
                                .toList(),
                    );
                  },
                ),
                Expanded(
                  child: matches.isEmpty
                      ? Center(child: Text(zh ? '没有匹配项' : 'No matches'))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (_, i) {
                            final item = matches[i];
                            return ListTile(
                              title: Text(
                                item.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${item.uri.host}\n${_detail(item)}',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap:
                                  item.qx?.enabled == false ||
                                      item.qx?.rewrite == true
                                  ? null
                                  : () => Navigator.pop(ctx, item),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(zh ? '取消' : 'Cancel'),
            ),
          ],
        ),
      ),
    );
  }

  Future<String?> _qx(String source) async {
    final entries = await widget.previewCatalog(source);
    if (!mounted) return null;
    final choice = await _select('Quantumult X', entries);
    if (choice == null || !mounted) return null;
    return _qxFilter(choice);
  }

  Future<String?> _qxFilter(RuleEntry choice) async {
    final qx = choice.qx!;
    String? device;
    if (qx.devices.isNotEmpty) {
      device = await _input(
        zh ? '本地设备标识' : 'Local device ID',
        zh ? '仅本次校验，不保存或发送' : 'Checked locally, never saved or sent',
      );
      if (device == null || !mounted) return null;
    }
    if (!qx.permits(device)) throw const _DeviceMismatch();
    if (!await _confirm(
      zh ? '下载并预览规则' : 'Download and preview rules',
      '${choice.uri}\n${_detail(choice)}',
    )) {
      return null;
    }
    if (!mounted) return null;
    final body = await widget.fetch(choice.uri);
    Future<({String document, String? providerTarget, int count})> preview(
      String? fallback,
    ) => compute(QxFilter.preview, (
      text: body,
      url: choice.uri.toString(),
      interval: qx.interval,
      force: qx.force,
      fallback: fallback,
      localOnly: qx.devices.isNotEmpty,
    ));
    ({String document, String? providerTarget, int count}) result;
    try {
      result = await preview(null);
    } on MissingQxTarget {
      if (!mounted) return null;
      final target = await _input(
        zh ? '为无动作规则指定策略' : 'Target for conditions without actions',
        zh ? 'DIRECT、REJECT 或已有策略组' : 'DIRECT, REJECT or a group name',
      );
      if (target == null || !mounted) return null;
      result = await preview(target);
    }
    if (!mounted) return null;
    final target = result.providerTarget;
    final details = <String>[
      if (qx.force != null)
        zh
            ? '全部动作将替换为 ${qx.force}，包括直连和拒绝。'
            : 'Every action, including direct and reject, becomes ${qx.force}.',
      if (target == null)
        zh
            ? '按原顺序导入一次，不自动更新。'
            : 'Import once in source order. Automatic updates are off.'
      else
        zh
            ? '保存后通过规则集更新，策略为 $target。应用活跃时每 15 分钟检查到期项，最短间隔 60 秒。'
            : 'Save as a rule provider targeting $target. While active, the app checks every 15 minutes. Minimum interval is 60 seconds.',
    ];
    if (!await _confirm(
      zh ? '导入 ${result.count} 条规则' : 'Import ${result.count} rules',
      details.join('\n'),
    )) {
      return null;
    }
    return result.document;
  }

  Future<String?> _download(String link) async {
    if (RuleResource.isQxCatalog(link)) return _qx(link);
    var uri = RuleResource.address(link);
    if (RuleResource.catalog(uri) != null) {
      final entries = await RuleResource.loadIndex(uri);
      if (!mounted) return null;
      final choice = await _select(uri.host, entries);
      if (choice == null || !mounted) return null;
      if (choice.qx != null) return _qxFilter(choice);
      uri = choice.uri;
    }
    if (!await _confirm(
      zh ? '下载并预览规则' : 'Download and preview rules',
      uri.toString(),
    )) {
      return null;
    }
    return widget.fetch(uri);
  }

  Future<void> _import(String action) async {
    if (_busy || !widget.enabled) return;
    setState(() => _busy = true);
    widget.onBusy(true);
    final original = widget.controller.text;
    try {
      String? text;
      switch (action) {
        case 'file':
          text = await ProfileDocument.pickRules();
        case 'url':
          final value = await _input(
            zh ? '规则或模块链接' : 'Rule or module link',
            'https://',
          );
          if (value != null && mounted) text = await _download(value);
        case 'scan':
          text = await _scan();
          if (text != null &&
              mounted &&
              RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(text.trim())) {
            text = await _download(text);
          }
        case 'input':
          text = original;
        default:
          text = action.startsWith('https://')
              ? await _download(action)
              : RuleDocument.preset(action);
      }
      if (text == null || !mounted) return;
      if (RuleResource.isQxCatalog(text)) {
        text = await _qx(text);
        if (text == null || !mounted) return;
      }
      final base = action == 'input' ? '' : original;
      final result = await compute(_preview, (base, text, null));
      if (!mounted) return;
      final String output;
      final List<String> omitted;
      if (result == null) {
        final target = await _input(
          zh ? '为无动作规则指定策略' : 'Target for conditions without actions',
          zh ? 'DIRECT、REJECT 或已有策略组' : 'DIRECT, REJECT or a group name',
        );
        if (target == null || !mounted) return;
        final second = await compute(RuleDocument.merge, (base, text, target));
        output = second.text;
        omitted = second.omitted;
      } else {
        output = result.text;
        omitted = result.omitted;
      }
      if (!mounted) return;
      if (omitted.isNotEmpty &&
          !await _confirm(
            zh
                ? '仅导入支持的路由和 DNS 设置'
                : 'Import supported routes and DNS settings',
            '${zh ? '以下部分将跳过，脚本不会运行。' : 'These sections will be skipped. Scripts will not run.'}\n${omitted.join(', ')}',
          )) {
        return;
      }
      if (!mounted || widget.controller.text != original) return;
      widget.controller.value = TextEditingValue(
        text: output,
        selection: const TextSelection.collapsed(offset: 0),
      );
    } catch (error) {
      if (mounted) {
        // Never show parser excerpts, which may contain private URLs or tokens.
        final (cn, en) = switch (error) {
          QxCoreUnavailable() => (
            '资源目录需要 Corduit 0.5.0 或更高版本。',
            'Quantumult X catalogs require Corduit 0.5.0 or later.',
          ),
          _DeviceMismatch() => (
            '此资源不适用于该设备。',
            'This resource is restricted to other devices.',
          ),
          SubscriptionStatus(:final status) => (
            '服务器返回 HTTP $status。请检查链接。',
            'HTTP $status. Check the download link.',
          ),
          SubscriptionTooLarge() || PlatformException(code: 'limit') => (
            '规则文件上限为 2 MiB，目录上限为 8 MiB。',
            'Files can be up to 2 MiB and catalogs up to 8 MiB.',
          ),
          TimeoutException() => (
            '下载超时，请检查网络。',
            'Download timed out. Check your connection.',
          ),
          ClientException() || SocketException() || HandshakeException() => (
            '下载失败，请检查网络、代理或 HTTPS 证书。',
            'Check the connection, proxy and HTTPS certificate.',
          ),
          NoModuleRoutes() => (
            '模块没有可导入的路由或 DNS 设置。不会运行脚本或启用 HTTPS 解密。',
            'This module has no supported routes or DNS settings. Scripts and HTTPS inspection stay disabled.',
          ),
          PlatformException(code: 'scan') => (
            '已取消扫码或相机不可用。',
            'Scan cancelled or camera unavailable.',
          ),
          _ => (
            '请检查 HTTPS 链接、文件格式、策略和重复的规则集或主机。',
            'Check the HTTPS URL, file format, target and duplicate providers or hosts.',
          ),
        };
        await AdaptiveDialog.show<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(zh ? '未导入规则' : 'Rules not imported'),
            content: Text(zh ? '$cn 原内容已保留。' : '$en Your draft was kept.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusy(false);
      }
    }
  }

  static ({String text, List<String> omitted})? _preview(
    (String, String, String?) input,
  ) {
    try {
      return RuleDocument.merge(input);
    } on MissingRuleTarget {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const SizedBox.square(
        dimension: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }
    MenuItemButton item(String id, String name) =>
        MenuItemButton(onPressed: () => _import(id), child: Text(name));
    return PageMenu(
      builder: (context, toggle, _) => IconButton(
        onPressed: toggle,
        icon: const Icon(Icons.playlist_add),
        tooltip: zh ? '导入规则和预设' : 'Import rules and presets',
      ),
      enabled: widget.enabled,
      items: [
        item('file', zh ? '从文件导入' : 'Import file'),
        item('url', zh ? '从链接导入' : 'Import URL'),
        if (PlatformUtils.isOHOS || Platform.isAndroid || Platform.isIOS)
          item('scan', zh ? '扫描二维码' : 'Scan QR code'),
        item('input', zh ? '解析当前输入' : 'Parse current text'),
        const Divider(),
        item(RuleResource.surge, 'Surge Modules'),
        item(RuleResource.rules, zh ? 'Surge 规则集' : 'Surge rules'),
        item(RuleResource.clash, 'ClashModule'),
        const Divider(),
        for (final name in RuleDocument.dns.keys) item(name, 'DNS · $name'),
        const Divider(),
        for (final name in RuleDocument.presets.keys)
          item(name, 'MetaCubeX · $name'),
      ],
    );
  }
}

class _DeviceMismatch implements Exception {
  const _DeviceMismatch();
}
