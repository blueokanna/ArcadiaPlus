import 'package:arcadia_expressive/material.dart';

import '../l10n/app_localizations.dart';
import '../services/dashboard_layout.dart';
import '../services/storage_service.dart';
import '../theme/app_motion.dart';
import '../theme/app_shapes.dart';
import 'app_bottom_sheet.dart';
import 'expressive_segmented_control.dart';

extension DashboardSectionPresentation on DashboardSection {
  IconData get icon => switch (this) {
    DashboardSection.connection => Icons.power_settings_new_rounded,
    DashboardSection.actions => Icons.tune_rounded,
    DashboardSection.traffic => Icons.show_chart_rounded,
    DashboardSection.exit => Icons.public_rounded,
    DashboardSection.system => Icons.info_outline_rounded,
  };

  String label(AppLocalizations l10n) => switch (this) {
    DashboardSection.connection => l10n.dashboardConnection,
    DashboardSection.actions => l10n.quickActions,
    DashboardSection.traffic => l10n.trafficStatistics,
    DashboardSection.exit => l10n.dashboardExit,
    DashboardSection.system => l10n.systemInformation,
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
  late final List<DashboardSection> _order;
  late final Set<DashboardSection> _hidden;
  late DashboardDensity _density;
  bool _saving = false;
  bool _saveFailed = false;

  @override
  void initState() {
    super.initState();
    final layout = _storage.dashboardLayout.value;
    _order = layout.order.toList();
    _hidden = layout.hidden.toSet();
    _density = layout.density;
  }

  void _reset() => setState(() {
    _order
      ..clear()
      ..addAll(DashboardSection.values);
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
        DashboardLayout(order: _order, hidden: _hidden, density: _density),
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
    final motion = AppMotion.enabled(context);
    final useLongPress = switch (theme.platform) {
      TargetPlatform.android ||
      TargetPlatform.fuchsia ||
      TargetPlatform.iOS => true,
      _ => false,
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(
                l10n.dashboardLayout,
                style: theme.textTheme.headlineSmall,
              ),
            ),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                header: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.dashboardDensity,
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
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
                    ],
                  ),
                ),
                buildDefaultDragHandles: false,
                itemCount: _order.length,
                // The HarmonyOS Flutter branch still uses the original index contract.
                // ignore: deprecated_member_use
                onReorder: (from, to) {
                  if (_saving) return;
                  setState(
                    () => _order.insert(
                      to > from ? to - 1 : to,
                      _order.removeAt(from),
                    ),
                  );
                },
                proxyDecorator: (child, _, animation) => AnimatedBuilder(
                  animation: animation,
                  child: child,
                  builder: (context, child) => Material(
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppShapes.large,
                    ),
                    color: colors.surfaceContainerHigh,
                    elevation: motion
                        ? AppMotion.standardCurve.transform(animation.value) * 4
                        : 0,
                    child: child,
                  ),
                ),
                itemBuilder: (context, index) {
                  final section = _order[index];
                  final visible = !_hidden.contains(section);
                  final grip = Tooltip(
                    message: l10n.dashboardReorder,
                    triggerMode: TooltipTriggerMode.manual,
                    child: const ColoredBox(
                      color: Colors.transparent,
                      child: SizedBox(
                        width: 44,
                        height: 48,
                        child: Icon(Icons.drag_indicator_rounded),
                      ),
                    ),
                  );
                  return Padding(
                    key: ValueKey(section),
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Material(
                      color: colors.surfaceContainerLow,
                      borderRadius: AppShapes.large,
                      child: ListTile(
                        leading: Icon(section.icon),
                        title: Text(section.label(l10n)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (section != DashboardSection.connection)
                              Semantics(
                                label: section.label(l10n),
                                child: Switch(
                                  value: visible,
                                  onChanged: _saving
                                      ? null
                                      : (enabled) => setState(() {
                                          if (enabled) {
                                            _hidden.remove(section);
                                          } else {
                                            _hidden.add(section);
                                          }
                                        }),
                                ),
                              ),
                            if (!_saving)
                              useLongPress
                                  ? ReorderableDelayedDragStartListener(
                                      index: index,
                                      child: grip,
                                    )
                                  : ReorderableDragStartListener(
                                      index: index,
                                      child: grip,
                                    ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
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
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(),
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
      ),
    );
  }
}
