import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';

import '../providers/general_settings_provider.dart';
import '../services/sniffer_settings.dart';
import '../utils/navigation.dart';
import '../utils/settings_feedback.dart';
import '../widgets/page_insets.dart';

class SnifferSettingsScreen extends StatelessWidget {
  const SnifferSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<GeneralSettingsProvider>();
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => popOrGoSettings(context),
        ),
        title: Text(zh ? '嗅探设置' : 'Sniffer Settings'),
      ),
      body: settings.isLoading
          ? const Center(child: CircularProgressIndicator())
          : SnifferForm(
              initial: settings.settings.sniffer,
              onSave: settings.setSniffer,
            ),
    );
  }
}

class SnifferForm extends StatefulWidget {
  const SnifferForm({super.key, required this.initial, required this.onSave});
  final SnifferSettings initial;
  final Future<void> Function(SnifferSettings) onSave;

  @override
  State<SnifferForm> createState() => _SnifferFormState();
}

class _SnifferFormState extends State<SnifferForm> {
  final _form = GlobalKey<FormState>();
  late final _ports = {
    for (final p in SnifferSettings.protocols)
      p: TextEditingController(text: widget.initial.ports[p]),
  };
  late final _override = Map.of(widget.initial.overrideDestination);
  late String? _strategy = widget.initial.strategy;
  late bool? _force = widget.initial.forceDnsMapping;
  bool _saving = false;
  bool _saved = false;
  int _revision = 0;

  @override
  void dispose() {
    for (final controller in _ports.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _saving) return;
    final draft = SnifferSettings(
      strategy: _strategy,
      forceDnsMapping: _force,
      ports: {
        for (final e in _ports.entries)
          if (e.value.text.trim().isNotEmpty)
            e.key: SnifferSettings.parsePorts(e.value.text)!.join(', '),
      },
      overrideDestination: Map.unmodifiable(_override),
    );
    setState(() => _saving = true);
    final saved = await saveSetting(context, widget.onSave(draft));
    if (!mounted) return;
    setState(() {
      _saving = false;
      _saved = saved;
    });
  }

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final inherit = zh ? '保持不变' : 'Do not modify';
    final choices = {
      '': inherit,
      'on': zh ? '开启' : 'On',
      'off': zh ? '关闭' : 'Off',
    };
    Widget choice(
      String title,
      String? value,
      ValueChanged<String?> update, {
      bool strategy = false,
    }) => DropdownButtonFormField<String>(
      key: ValueKey((title, _revision)),
      isExpanded: true,
      decoration: InputDecoration(labelText: title),
      initialValue: value ?? '',
      items: [
        for (final item in {
          ...choices,
          if (strategy) 'auto': zh ? '按规则自动判断' : 'Automatic',
        }.entries)
          DropdownMenuItem(value: item.key, child: Text(item.value)),
      ],
      onChanged: (s) => setState(() => update(s == '' ? null : s)),
    );
    String? state(bool? value) => value == null
        ? null
        : value
        ? 'on'
        : 'off';
    return AbsorbPointer(
      absorbing: _saving,
      child: Form(
        key: _form,
        onChanged: () {
          if (_saved) setState(() => _saved = false);
        },
        child: SingleChildScrollView(
          padding: PageInsets.scroll(context, const EdgeInsets.all(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                zh ? '保持不变时沿用订阅设置。覆盖目标会使用 HTTP Host 或 TLS、QUIC 握手里的域名连接，端口不变。' : 'Unchanged fields follow the profile. Destination override connects to the HTTP Host or the name in the TLS or QUIC handshake on the original port.',
              ),
              const SizedBox(height: 12),
              choice(
                zh ? '策略' : 'Strategy',
                _strategy,
                (v) => _strategy = v,
                strategy: true,
              ),
              for (final p in SnifferSettings.protocols) ...[
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p, style: Theme.of(context).textTheme.titleMedium),
                        TextFormField(
                          key: ValueKey('sniffer-$p-ports'),
                          controller: _ports[p],
                          decoration: InputDecoration(
                            labelText: zh ? '嗅探端口' : 'Sniff $p Ports',
                            hintText: inherit,
                            helperText: zh
                                ? '留空保持不变，例如 80, 8080-8880'
                                : 'Leave blank to inherit, e.g. 80, 8080-8880',
                          ),
                          autocorrect: false,
                          enableSuggestions: false,
                          validator: (s) =>
                              SnifferSettings.parsePorts(s ?? '') == null
                              ? (zh
                                    ? '请输入 1–65535 内的端口或范围'
                                    : 'Enter ports or ranges within 1–65535')
                              : null,
                        ),
                        choice(
                          zh ? '覆盖目标地址' : 'Override Destination',
                          state(_override[p]),
                          (v) {
                            if (v == null) {
                              _override.remove(p);
                            } else {
                              _override[p] = v == 'on';
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              choice(
                zh ? '强制嗅探 DNS 映射' : 'Force DNS Mapping',
                state(_force),
                (v) => _force = v == null ? null : v == 'on',
              ),
              const SizedBox(height: 20),
              if (_saved)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    zh
                        ? '已保存，重新加载配置后生效。'
                        : 'Saved. Reload the profile to apply changes.',
                  ),
                ),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(zh ? '保存' : 'Save'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _form.currentState?.reset();
                  for (final field in _ports.values) {
                    field.clear();
                  }
                  _override.clear();
                  _saved = false;
                  _force = null;
                  _strategy = null;
                  _revision++;
                }),
                child: Text(zh ? '全部恢复为保持不变' : 'Reset all to profile defaults'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
