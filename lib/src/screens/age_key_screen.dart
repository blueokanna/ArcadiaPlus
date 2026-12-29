import 'dart:convert';

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/services.dart';

import '../rust/api.dart' as api;
import '../services/native_core_service.dart';
import '../theme/app_shapes.dart';
import '../utils/navigation.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/page_insets.dart';
import '../widgets/settings_picker.dart';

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
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(zh ? '生成Age密钥' : 'Generate Age key'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
      ),
      body: SingleChildScrollView(
        padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                _AgePanel(
                  children: [
                    Text(
                      zh ? '密钥在本机生成。离开页面或切换应用前，请安全保存未加密的私钥。' : 'Keys are generated on this device. Store the unencrypted identity securely before leaving this page or switching apps.',
                      style: theme.textTheme.bodyMedium,
                    ),
                    Text(
                      zh ? '算法' : 'Algorithm',
                      style: theme.textTheme.labelLarge,
                    ),
                    _AgeColumns(
                      first: SettingsPicker(
                        label: zh ? '算法' : 'Algorithm',
                        value: _algorithm,
                        stretch: true,
                        options: const {
                          'X25519': 'X25519',
                          'MLKEM768-X25519': 'MLKEM768-X25519',
                          'ED25519': 'Ed25519',
                        },
                        onChanged: _busy || _secret != null
                            ? null
                            : (value) => setState(() => _algorithm = value),
                      ),
                      second: _secret == null
                          ? AdaptiveButton(
                              onPressed: _busy ? null : _create,
                              style: FilledButton.styleFrom(
                                shape: AppShapes.largeControl,
                              ),
                              child: _AgeActionLabel(
                                icon: Icons.key_outlined,
                                label: _busy
                                    ? (zh ? '正在生成…' : 'Generating…')
                                    : (zh ? '生成密钥' : 'Generate'),
                              ),
                            )
                          : AdaptiveOutlinedButton(
                              onPressed: () => setState(_clear),
                              style: OutlinedButton.styleFrom(
                                shape: AppShapes.largeControl,
                              ),
                              child: Text(zh ? '清除本次密钥' : 'Clear keys'),
                            ),
                    ),
                    if (_algorithm == 'ED25519')
                      Text(
                        zh ? '使用兼容 age 的 OpenSSH Ed25519 格式。' : 'Uses the OpenSSH Ed25519 format supported by age.',
                        style: theme.textTheme.bodySmall,
                      ),
                  ],
                ),
                if (_recipient case final String recipient)
                  _AgeColumns(
                    first: _AgePanel(
                      title: zh ? '公钥' : 'Recipient',
                      children: [
                        _KeyValue(recipient),
                        AdaptiveTextButton(
                          onPressed: _copyRecipient,
                          child: _AgeActionLabel(
                            icon: Icons.copy_rounded,
                            label: zh ? '复制公钥' : 'Copy recipient',
                          ),
                        ),
                      ],
                    ),
                    second: _AgePanel(
                      title: zh ? '私钥' : 'Identity',
                      children: [
                        if (_visible) ...[
                          Text(
                            zh ? '注意截屏、剪贴板历史及跨设备同步。' : 'Take care with screenshots, clipboard history and device sync.',
                            style: theme.textTheme.bodySmall,
                          ),
                          _KeyValue(utf8.decode(_secret!)),
                        ],
                        AdaptiveTextButton(
                          onPressed: () => setState(() => _visible = !_visible),
                          child: _AgeActionLabel(
                            icon: _visible
                                ? Icons.visibility_off
                                : Icons.visibility,
                            label: _visible
                                ? (zh ? '隐藏私钥' : 'Hide identity')
                                : (zh ? '显示私钥' : 'Reveal identity'),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AgeColumns extends StatelessWidget {
  const _AgeColumns({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final width = constraints.maxWidth;
      const spacing = 12.0;
      final cell = width >= 520 * scale ? (width - spacing) / 2 : width;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          SizedBox(width: cell, child: first),
          SizedBox(width: cell, child: second),
        ],
      );
    },
  );
}

class _AgePanel extends StatelessWidget {
  const _AgePanel({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: AppShapes.card,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (title case final String heading)
              Semantics(
                header: true,
                child: Text(heading, style: theme.textTheme.titleMedium),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _KeyValue extends StatelessWidget {
  const _KeyValue(this.value);

  final String value;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: AppShapes.medium,
    ),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 184),
        child: SingleChildScrollView(
          primary: false,
          child: SelectableText(
            value,
            style: const TextStyle(fontFamily: 'monospace'),
          ),
        ),
      ),
    ),
  );
}

class _AgeActionLabel extends StatelessWidget {
  const _AgeActionLabel({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    mainAxisAlignment: MainAxisAlignment.center,
    spacing: 8,
    children: [
      Icon(icon, size: 18),
      Flexible(child: Text(label)),
    ],
  );
}
