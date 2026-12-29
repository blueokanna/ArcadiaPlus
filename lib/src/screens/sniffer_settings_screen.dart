import 'package:arcadia_expressive/material.dart';
import 'package:provider/provider.dart';
import 'package:arcadiaplus/src/theme/app_shapes.dart';

import '../providers/general_settings_provider.dart';
import '../services/sniffer_settings.dart';
import '../utils/navigation.dart';
import '../utils/settings_feedback.dart';
import '../widgets/adaptive_button.dart';
import '../widgets/page_insets.dart';
import '../widgets/settings_picker.dart';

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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final inherit = zh ? '沿用配置' : 'Use profile';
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
    }) => _Field(
      label: title,
      child: SettingsPicker(
        label: title,
        value: value ?? '',
        stretch: true,
        options: {...choices, if (strategy) 'auto': zh ? '自动' : 'Automatic'},
        onChanged: (next) => setState(() {
          update(next.isEmpty ? null : next);
          _saved = false;
        }),
      ),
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
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 840),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Material(
                    shape: AppShapes.card,
                    color: colors.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: _SnifferFields(
                        minimumWidth: 360,
                        fields: [
                          choice(
                            zh ? '嗅探策略' : 'Sniffing strategy',
                            _strategy,
                            (v) => _strategy = v,
                            strategy: true,
                          ),
                          choice(
                            zh ? '强制嗅探 DNS 映射' : 'Force DNS Mapping',
                            state(_force),
                            (v) => _force = v == null ? null : v == 'on',
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    header: true,
                    child: Text(
                      zh ? '协议与端口' : 'Protocols and ports',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    zh
                        ? '端口留空时沿用配置，多个端口或范围用逗号分隔，如 80, 8080-8880。覆盖目标地址时使用嗅探到的域名，保留原端口。'
                        : 'Leave ports blank to use the profile, or enter a list such as 80, 8080-8880. Overrides use the detected hostname and keep the original port.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (final p in SnifferSettings.protocols) ...[
                    _ProtocolSection(
                      protocol: p,
                      ports: _Field(
                        label: zh ? '嗅探端口' : 'Ports',
                        child: TextFormField(
                          key: ValueKey('sniffer-$p-ports'),
                          controller: _ports[p],
                          decoration: InputDecoration(
                            hintText: inherit,
                            isDense: true,
                            constraints: const BoxConstraints(minHeight: 48),
                            errorMaxLines: 8,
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
                      ),
                      destination: choice(
                        zh ? '覆盖目标地址' : 'Override destination',
                        state(_override[p]),
                        (v) {
                          if (v == null) {
                            _override.remove(p);
                          } else {
                            _override[p] = v == 'on';
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 4),
                  ],
                  const SizedBox(height: 12),
                  if (_saved)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        zh
                            ? '已保存，重新加载配置后生效。'
                            : 'Saved. Reload the profile to apply changes.',
                      ),
                    ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      AdaptiveTextButton(
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _form.currentState?.reset();
                                for (final field in _ports.values) {
                                  field.clear();
                                }
                                _override.clear();
                                _saved = false;
                                _force = null;
                                _strategy = null;
                              }),
                        child: Text(
                          zh ? '全部恢复为配置默认值' : 'Reset all to profile defaults',
                        ),
                      ),
                      AdaptiveButton(
                        onPressed: _saving ? null : _save,
                        child: Text(zh ? '保存' : 'Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProtocolSection extends StatelessWidget {
  const _ProtocolSection({
    required this.protocol,
    required this.ports,
    required this.destination,
  });

  final String protocol;
  final Widget ports;
  final Widget destination;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(
          protocol == SnifferSettings.protocols.first ? 28 : 6,
        ),
        bottom: Radius.circular(
          protocol == SnifferSettings.protocols.last ? 28 : 6,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Container(
                decoration: ShapeDecoration(
                  color: colors.secondaryContainer,
                  shape: AppShapes.pill,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                child: Text(
                  protocol,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSecondaryContainer,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            _SnifferFields(minimumWidth: 276, fields: [ports, destination]),
          ],
        ),
      ),
    );
  }
}

class _SnifferFields extends StatelessWidget {
  const _SnifferFields({required this.minimumWidth, required this.fields});

  final double minimumWidth;
  final List<Widget> fields;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final width = constraints.maxWidth;
      const spacing = 12.0;
      final cell = width >= minimumWidth * scale
          ? (width - spacing) / 2
          : width;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [
          for (final field in fields) SizedBox(width: cell, child: field),
        ],
      );
    },
  );
}

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 4),
      child,
    ],
  );
}
