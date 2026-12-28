import 'dart:convert';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';

import '../rust/api.dart' as api;
import '../services/native_core_service.dart';
import '../utils/navigation.dart';
import '../widgets/page_insets.dart';

Future<Uint8List> _generate(String algorithm) async {
  if (!await NativeCoreService.instance.initialize()) {
    throw StateError('Native core unavailable');
  }
  return api.generateAgeKey(algorithm: algorithm);
}

class AgeKeyScreen extends StatefulWidget {
  const AgeKeyScreen({super.key, this.generate = _generate});
  final Future<Uint8List> Function(String) generate;

  @override
  State<AgeKeyScreen> createState() => _AgeKeyScreenState();
}

class _AgeKeyScreenState extends State<AgeKeyScreen>
    with WidgetsBindingObserver {
  String _algorithm = 'X25519';
  Uint8List? _secret;
  String? _recipient;
  bool _visible = false;
  bool _busy = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  void _clear() {
    _generation++;
    _secret?.fillRange(0, _secret!.length, 0);
    _secret = null;
    _recipient = null;
    _visible = false;
    _busy = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && (_busy || _secret != null)) {
      setState(_clear);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clear();
    super.dispose();
  }

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';

  Future<void> _create() async {
    if (_busy || _secret != null) return;
    final generation = ++_generation;
    setState(() => _busy = true);
    Uint8List? bytes;
    try {
      bytes = await widget.generate(_algorithm);
      if (!mounted || generation != _generation) return;
      final pair = jsonDecode(utf8.decode(bytes)) as Map;
      final recipient = pair['recipient'] as String;
      final identity = pair['identity'] as String;
      if (pair['algorithm'] != _algorithm ||
          recipient.isEmpty ||
          identity.isEmpty) {
        throw const FormatException();
      }
      setState(() {
        _secret = utf8.encode(identity);
        _recipient = recipient;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _zh ? '无法生成密钥，请确认已加载支持 age 的 Corduit 0.5.0 或更高版本。' : 'Could not generate a key. Check that Corduit 0.5.0 or later with age support is loaded.',
          ),
        ),
      );
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _copyRecipient() async {
    final recipient = _recipient;
    if (recipient == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: recipient));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_zh ? '已复制公钥' : 'Recipient copied')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_zh ? '无法访问剪贴板' : 'Clipboard unavailable')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = _zh;
    return Scaffold(
      appBar: AppBar(
        title: Text(zh ? '生成 age 密钥' : 'Generate age key'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
      ),
      body: ListView(
        padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
        children: [
          Text(
            zh ? '密钥仅在本机生成。私钥未加密，请在离开页面或切换应用前安全保存。应用不会将密钥写入配置。' : 'Keys are generated on this device. Store the unencrypted identity securely before leaving this page or switching apps. Keys are excluded from profiles.',
          ),
          const SizedBox(height: 20),
          DropdownButtonFormField<String>(
            decoration: InputDecoration(labelText: zh ? '算法' : 'Algorithm'),
            isExpanded: true,
            initialValue: _algorithm,
            items: [
              for (final algorithm in ['X25519', 'MLKEM768-X25519', 'ED25519'])
                DropdownMenuItem(value: algorithm, child: Text(algorithm)),
            ],
            onChanged: _busy || _secret != null
                ? null
                : (value) => setState(() => _algorithm = value!),
          ),
          if (_algorithm == 'ED25519')
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                zh
                    ? '使用兼容 age 的 OpenSSH Ed25519 格式。'
                    : 'Uses the OpenSSH Ed25519 format supported by age.',
              ),
            ),
          const SizedBox(height: 20),
          if (_secret == null)
            FilledButton.icon(
              onPressed: _busy ? null : _create,
              icon: const Icon(Icons.key_outlined),
              label: Text(zh ? '生成密钥' : 'Generate'),
            ),
          if (_recipient case final String recipient) ...[
            Text(
              zh ? '公钥' : 'Recipient',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: SingleChildScrollView(
                child: SelectableText(
                  recipient,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _copyRecipient,
              icon: const Icon(Icons.copy),
              label: Text(zh ? '复制公钥' : 'Copy recipient'),
            ),
            const Divider(),
            Text(
              zh ? '私钥' : 'Identity',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_visible) ...[
              Text(
                zh ? '注意截屏、剪贴板历史及跨设备同步。' : 'Take care with screenshots, clipboard history and device sync.',
              ),
              const SizedBox(height: 8),
              SelectableText(
                utf8.decode(_secret!),
                style: const TextStyle(fontFamily: 'monospace'),
              ),
            ],
            TextButton.icon(
              onPressed: () => setState(() => _visible = !_visible),
              icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
              label: Text(
                _visible
                    ? (zh ? '隐藏私钥' : 'Hide identity')
                    : (zh ? '显示私钥' : 'Reveal identity'),
              ),
            ),
            OutlinedButton(
              onPressed: () => setState(_clear),
              child: Text(zh ? '清除本次密钥' : 'Clear keys'),
            ),
          ],
        ],
      ),
    );
  }
}
