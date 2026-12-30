import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../services/dashboard_layout.dart';
import '../services/storage_service.dart';
import 'app_bottom_sheet.dart';
import 'expressive_segmented_control.dart';

extension DashboardSectionPresentation on DashboardSection {
  IconData get icon => switch (this) {
    DashboardSection.connection => Icons.power_settings_new_rounded,
    DashboardSection.actions => Icons.tune_rounded,
    DashboardSection.services => Icons.monitor_heart_outlined,
    DashboardSection.traffic => Icons.swap_vert_rounded,
    DashboardSection.exit => Icons.public_rounded,
    DashboardSection.speed => Icons.speed_rounded,
  };

  String label(AppLocalizations l10n) => switch (this) {
    DashboardSection.connection => l10n.dashboardConnection,
    DashboardSection.actions => l10n.quickActions,
    DashboardSection.services => l10n.serviceStatus,
    DashboardSection.traffic => l10n.trafficStatistics,
    DashboardSection.exit => l10n.dashboardExit,
    DashboardSection.speed => l10n.networkSpeedTest,
  };
}

Future<void> showDashboardLayoutEditor(BuildContext context) =>
    showAppBottomSheet<void>(
      context: context,
      enableDrag: false,
      showDragHandle: true,
      builder: (_) => const _DashboardLayoutEditor(),
    );

class _DashboardLayoutEditor extends StatefulWidget {
  const _DashboardLayoutEditor();

  @override
  State<_DashboardLayoutEditor> createState() => _DashboardLayoutEditorState();
}

class _DashboardLayoutEditorState extends State<_DashboardLayoutEditor> {
  final _storage = StorageService.instance;
  late final Set<DashboardSection> _hidden;
  late DashboardDensity _density;
  bool _saving = false;
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    final layout = _storage.dashboardLayout.value;
    _hidden = layout.hidden.toSet();
    _density = layout.density;
  }

  void _reset() => setState(() {
    _hidden.clear();
    _density = DashboardDensity.comfortable;
    _saveFailed = false;
  });

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    try {
      await _storage.saveDashboardLayout(
        DashboardLayout(hidden: _hidden, density: _density),
      );
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveFailed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n =
        AppLocalizations.of(context) ?? AppLocalizations(const Locale('en'));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: 560,
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 8,
                children: [
                  Text(
                    l10n.dashboardLayout,
                    style: theme.textTheme.headlineSmall,
                  ),
                  Text(
                    l10n.dashboardDensity,
                    style: theme.textTheme.titleSmall,
                  ),
                  ExpressiveSegmentedControl<DashboardDensity>(
                    selected: _density,
                    segments: [
                      ButtonSegment(
                        value: DashboardDensity.comfortable,
                        label: Text(l10n.dashboardComfortable),
                      ),
                      ButtonSegment(
                        value: DashboardDensity.compact,
                        label: Text(l10n.dashboardCompact),
                      ),
                    ],
                    onChanged: _saving
                        ? null
                        : (density) => setState(() => _density = density),
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(DashboardSection.connection.icon),
                    title: Text(l10n.dashboardConnection),
                    trailing: const Icon(Icons.lock_outline_rounded),
                  ),
                  for (final section in DashboardSection.values.skip(1))
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(section.icon),
                      title: Text(section.label(l10n)),
                      value: !_hidden.contains(section),
                      onChanged: _saving
                          ? null
                          : (visible) => setState(() {
                              if (visible) {
                                _hidden.remove(section);
                              } else {
                                _hidden.add(section);
                              }
                            }),
                    ),
                ],
              ),
            ),
          ),
          if (_saveFailed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                l10n.dashboardSaveError,
                style: TextStyle(color: colors.error),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: _saving ? null : _reset,
                  child: Text(l10n.reset),
                ),
                TextButton(
                  onPressed: _saving ? null : () => Navigator.of(context).pop(),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(l10n.save),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
